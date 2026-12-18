# Stage 04: model deployments

`LLMInferenceService` resources (KServe with llm-d, vLLM runtime), each with a `MaaSModelRef`
that registers the model with Models as a Service. Status: H200 directories are Red Hat
validated configurations, not run on H200 hardware here; `l40s/gemma-4-31b/` runs on the
development cluster; the rest is drafted and to test.

## Directories

Apply one directory per model name: directories with the same model name create the same
resources and replace each other.

| Directory | Model name (what clients send) | Accelerator | Replicas x GPUs | Context | Status |
|---|---|---|---|---|---|
| `namespace/` | (namespace `maas-models` with the gateway access label) | none | | | included by every directory below |
| `h200/` | `gemma-4-31b` (Gemma 4 31B FP8-block) and `gpt-oss-120b` | H200 | 1 x 1 each, 2 GPUs in total | 131072 | Red Hat validated configuration |
| `l40s/gemma-4-31b/` | `gemma-4-31b-l40s` (Gemma 4 31B FP8-dynamic) | L40S | 2 x 2 (TP 2), 4 GPUs | 65536 | Not validated by Red Hat; runs on the development cluster |
| `l40s/gpt-oss-120b/` | `gpt-oss-120b-l40s` | L40S | 1 x 4 (TP 4), 4 GPUs | 131072 | Not validated by Red Hat; to test |
| `h200-l40s/` | `gemma-4-31b` (H200) and `gemma-4-31b-l40s` (L40S, one replica) | 1 H200 and 2 L40S | 1 x 1 and 1 x 2 | 131072 and 65536 | as the source manifests |
| [`inkling-2-mini/`](inkling-2-mini/README.md) (optional) | `inkling-2-mini` | H200 | 1 x 1 | 262144 | Not validated by Red Hat; upstream vLLM image; to test |
| [`nemotron-3-5-super-vl/`](nemotron-3-5-super-vl/README.md) (optional) | `nemotron-3-5-super-vl` | H200 | 1 x 1 | 262144 | Not validated by Red Hat; upstream vLLM image; to test |

On a single node with 4x L40S, deploy one of the `l40s/` directories at a time.

`h200-l40s/gemma-4-31b-h200-l40s.yaml` is a dedicated manifest for a cluster with both GPU
types. It matches `h200/gemma-4-31b.yaml` and `l40s/gemma-4-31b/`, except that the L40S
deployment runs one replica; keep them in sync when you change one of them. Use it with
`05-subscriptions/h200-l40s/`.

The optional models load their files from S3 and use an upstream vLLM image. Their READMEs
list the extra prerequisites.

## Prerequisites

- Stages 00 to 03 are complete: OpenShift AI with MaaS, Connectivity Link and the Gateway
  `maas-default-gateway` in `openshift-ingress`. Without the Kuadrant `AuthPolicy` CRD, the
  OpenShift AI controller does not keep the model's HTTPRoute.
- The Gateway's `allowedRoutes` selects namespaces labelled
  `maas.opendatahub.io/gateway-access: "true"` (set in `namespace/namespace.yaml`).
- The ModelCar images are mirrored (see [`mirror/`](../../mirror/)) and pullable with the
  cluster's global pull secret.
- GPU nodes carry the `nvidia.com/gpu.product` label used in `nodeSelector` (`NVIDIA-H200` or
  `NVIDIA-L40S`; check with `oc get nodes -L nvidia.com/gpu.product`) and the
  `nvidia.com/gpu:NoSchedule` taint, which the manifests tolerate.
- Each GPU node has enough disk for the ModelCar images (33 GB for Gemma, 65 GB for gpt-oss).

## Placeholders

The core directories (`h200/`, `l40s/`, `h200-l40s/`) have no placeholders. Values you may need
to change for your hardware:

| Value | File | Meaning |
|---|---|---|
| `nvidia.com/gpu.product: NVIDIA-H200` or `NVIDIA-L40S` | each model manifest, `nodeSelector` | GPU product label of your nodes, if it differs |
| `--max-model-len` | each model manifest, `args` | context length; must fit the KV cache of the GPU (see [`NOTES.md`](NOTES.md)) |
| `replicas` | each model manifest | number of model replicas; each needs the GPUs listed above |

The optional models add `<bucket-name>` and the S3 Secret values; see their READMEs.

## Apply

Manual:

```bash
# Review first (use the directory that matches your GPUs)
oc kustomize manifests/04-models/h200
oc apply -k manifests/04-models/h200
```

Then apply the matching stage 05 directory: the `MaaSModelRef` becomes `Ready` only after a MaaS
authorization policy and a subscription reference the model.

GitOps: one Argo CD Application per chosen directory, synced after stage 03 and before stage
05. Nothing in the core directories is manual.

Interactions with later stages:

- Stage 07 overlays include the L40S or H200 Gemma directory of this stage and add the
  scheduler configuration. While stage 07 is in use, apply its overlay instead of this
  directory. Applying this directory again removes the scheduler configuration reference, but
  KServe keeps the last configuration; apply `07-llmd-scaling/<gpu>/intelligent/` to return to
  the default.
- Changing the manifest of a running model (for example `args` or `spec.tracing`) rolls its
  pods. With all GPUs in use, the new pod cannot start; see Troubleshooting.

## Verify

```bash
oc get llminferenceservice,maasmodelref -n maas-models          # READY True (MaaSModelRef after stage 05)
oc get pods -n maas-models -o wide                               # vLLM pods Running on GPU nodes, scheduler pods Running
oc logs -n maas-models <vllm-pod> -c main | grep -iE 'vllm version|backend|max_model_len|KV cache'
```

After stage 05, with a personal API key:

```bash
curl -s https://<maas-host>/v1/models -H "Authorization: Bearer $KEY"     # lists publishers/maas-models/models/<model>
curl -s https://<maas-host>/maas-models/<model>/v1/chat/completions \
  -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{"model":"<model>","messages":[{"role":"user","content":"Say OK."}],"max_tokens":200}'
```

Expected: HTTP 200 with an answer; without a key HTTP 401. Gemma has thinking on by default and
the reasoning counts against `max_tokens`, so a small budget can end before the answer starts.

## Troubleshooting

| Symptom | Cause and action |
|---|---|
| Pod `Pending`, `Insufficient nvidia.com/gpu` | Not enough free GPUs, often during a rolling update when all GPUs are in use. Scale `replicas` down by one, wait for the new pod, scale back |
| Pod `Pending`, node selector or taint mismatch | Wrong `nvidia.com/gpu.product` value; check `oc get nodes -L nvidia.com/gpu.product` |
| `ImagePullBackOff` on the ModelCar | Image not mirrored or the digest mirror is missing; check the ImageDigestMirrorSet and [`mirror/`](../../mirror/) |
| HTTPRoute shows `ResolvedRefs=False`, `InvalidKind` for a short time | Expected: the controller switches the InferencePool API group and the route resolves (see `NOTES.md`) |
| HTTPRoute missing or not attached | Connectivity Link or the Gateway missing (stage 03), or the namespace lacks the gateway access label |
| `MaaSModelRef` not `Ready` | No access policy or subscription references the model yet: apply stage 05 |
| HTTP 404 on `/v1/chat/completions` at the root path | The root path needs the fully qualified model name `publishers/maas-models/models/<model>`; use `/maas-models/<model>/v1/...` with the short name |
| Answer empty, `finish_reason: length` | Reasoning used up `max_tokens`; raise it or turn thinking off per request |

Design notes, the vLLM argument wiring, development cluster observations, optional tracing and
the open tests are in [`NOTES.md`](NOTES.md).
