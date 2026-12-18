# Optional model: Inkling 2 Mini

Deploys [RedHatAI/Inkling-2-Mini](https://huggingface.co/RedHatAI/Inkling-2-Mini) on one H200
and registers it with MaaS as `inkling-2-mini`. It is a multimodal looped MoE model (26.4B
parameters, 3.4B active, about 20 GB of mixed NVFP4 and MXFP8 weights) with tool calling,
reasoning and a context of up to 1,048,576 tokens (the manifest sets 262144). Status: **not
validated by Red Hat**, drafted, to test.

## Directories

| Directory | Content | GPUs |
|---|---|---|
| `inkling-2-mini/` | LLMInferenceService and MaaSModelRef `inkling-2-mini`, upstream vLLM 0.35.0 image, model files from S3 | 1x H200 |
| `../s3-secret-template.yaml` | Template for the Secret `model-storage-s3` (shared with the other S3 models) | |
| `../../05-subscriptions/h200-inkling-2-mini/` | Stage 05 access policy and subscriptions with this model added | |

## Prerequisites

Everything in [the stage 04 prerequisites](../README.md#prerequisites), plus:

- **Mirror** `docker.io/vllm/vllm-openai@sha256:2bc6605febd23ee04e059289f098f85346c403fb43c674df16279ed1aeb7d9ff`
  (linux/amd64, about 10 GB) with oc-mirror `additionalImages` (listed in
  [`mirror/`](../../../mirror/)), and add `docker.io/vllm` to an ImageDigestMirrorSet.
- **Model files in S3.** On a connected host, download the pinned revision and upload it
  unchanged. Move the files into the disconnected network by your approved transfer process.

  ```bash
  hf download RedHatAI/Inkling-2-Mini \
    --revision f98b94b6845acc56d7070b2f0536de90d035affa --local-dir inkling-2-mini
  rm -rf inkling-2-mini/.cache    # Hugging Face download metadata, not needed
  aws s3 sync inkling-2-mini/ s3://<bucket-name>/models/inkling-2-mini/f98b94b6/ \
    --endpoint-url https://<s3-endpoint>
  ```

- **S3 Secret.** Create `model-storage-s3` in `maas-models` from
  [`../s3-secret-template.yaml`](../s3-secret-template.yaml). If the S3 endpoint uses a private
  CA, add the CA to DSCInitialization `spec.trustedCABundle.customCABundle`; the operator copies
  it into the `odh-kserve-custom-ca-bundle` ConfigMap, which the init container mounts.
- **Disk on the GPU node.** The emptyDir needs about 21 GB of ephemeral storage.
- **GPU driver for CUDA 13.2.** The image is built on CUDA 13.2. GPU Feature Discovery labels
  each GPU node with the driver version and the highest CUDA version it supports:

  ```bash
  oc get nodes -l nvidia.com/gpu.product=NVIDIA-H200 \
    -L nvidia.com/cuda.driver-version.full,nvidia.com/cuda.runtime-version.full
  ```

  If the CUDA version is below 13.2, upgrade the driver through the ClusterPolicy, or try the
  CUDA forward compatibility libraries in the image by adding `VLLM_ENABLE_CUDA_COMPATIBILITY=1`
  to `env` (data center GPUs only; to test).

## Placeholders

| Placeholder | File | Meaning |
|---|---|---|
| `<bucket-name>` | `inkling-2-mini.yaml`, `spec.model.uri` | bucket with the model files; keep the prefix and the trailing slash |
| `<access-key-id>`, `<secret-access-key>`, `<region>`, `<s3-endpoint>` | `../s3-secret-template.yaml` | S3 credentials and endpoint (read-only access to the model prefix is enough) |

## Apply

```bash
oc kustomize manifests/04-models/inkling-2-mini
oc apply -k manifests/04-models/inkling-2-mini
oc apply -k manifests/05-subscriptions/h200-inkling-2-mini
```

Without the stage 05 overlay the `MaaSModelRef` does not become `Ready`. GitOps: sync this
directory like the other stage 04 directories; the Secret `model-storage-s3` stays a manual step.

## Verify

```bash
oc get llminferenceservice,maasmodelref inkling-2-mini -n maas-models
oc logs -n maas-models <pod> -c storage-initializer | tail          # all files downloaded
oc logs -n maas-models <pod> -c main | grep -iE 'vllm version|tokenizer_mode|dspark|max_model_len|KV cache'
```

Expected: both resources `Ready`; vLLM 0.35.0 with `tokenizer_mode='inkling'`.

## Client notes

- Reasoning is on by default (effort 0.9, the same as `high`). A request sets it with
  `reasoning_effort`: `none`, `minimal`, `low`, `medium`, `high`, `xhigh` or `max`. Even
  `none` does not turn reasoning off completely (model card). Source: vLLM v0.35.0,
  `vllm/renderers/inkling.py`, `vllm/renderers/params.py`.
- The model card reports long reasoning loops, especially when debugging code. Set a maximum
  output and a limit on agent turns in clients.
- `tool_choice: "required"` and a named tool choice fall back to `auto` with this parser.

## Troubleshooting

| Symptom | Cause and action |
|---|---|
| `storage-initializer` fails with a TLS error | Private CA of the S3 endpoint not in `spec.trustedCABundle.customCABundle` |
| `storage-initializer` fails with access denied | Wrong keys or bucket in `model-storage-s3` or `spec.model.uri` |
| `main` fails with a CUDA or driver error | Driver below CUDA 13.2; see Prerequisites |
| Pod evicted for ephemeral storage | Less than about 21 GB free on the node |

## Why it differs from the core manifests

- **vLLM 0.35.0, upstream image.** The Inkling 2 architecture, its renderer, the `inkling`
  tool and reasoning parsers and the DSpark speculator first ship in vLLM 0.35.0. The
  OpenShift AI 3.5.2 image has vLLM 0.24.0, so the manifest sets `image` to the community image
  `docker.io/vllm/vllm-openai:v0.35.0` by digest. Red Hat does not support this image.
  Source: `vllm-project/vllm`, tag `v0.35.0` (commit `4cc0dd4c`),
  `vllm/model_executor/models/registry.py`, `vllm/models/inkling2/`.
- **The preset still applies.** `kserve-config-llm-template` starts `vllm serve /mnt/models`
  through `/bin/bash -c`, not through the image entry point, and adds TLS, port and model names.
  The flags it adds (`--enable-ssl-refresh`, `--disable-access-log-for-endpoints`,
  `--shutdown-timeout`) exist in vLLM 0.35.0. The llm-d scheduler reads the same
  `vllm:` metrics. Source: `red-hat-data-services/kserve`, commit `ca4a57f8`,
  `config/llmisvcconfig/config-llm-template.yaml`.
- **Model files from S3, not from a ModelCar.** `spec.model.uri` is an `s3://` prefix. KServe
  adds the `storage-initializer` init container, which downloads every object under the prefix
  to an emptyDir mounted at `/mnt/models`, and then starts vLLM. Credentials and endpoint come
  from the Secret named in the `serving.kserve.io/storageSecretName` annotation. Every new pod
  downloads the files again (about 21 GB). Source: `red-hat-data-services/kserve`, commit
  `ca4a57f8`, `pkg/controller/v1alpha2/llmisvc/workload_storage.go`,
  `python/storage/kserve_storage/kserve_storage.py`.
- **NVFP4 on Hopper.** NVFP4 is a Blackwell format. On H200, vLLM 0.35.0 runs the experts with
  BF16 activations and NVFP4 or MXFP8 weights (`vllm/models/inkling2/nvidia/ops/moe_sm90.py`).
  The vLLM recipe lists H200 as verified.

## To test

| # | Test | Expected result |
|---|---|---|
| 0 | S3 download in the `storage-initializer` init container (`oc logs <pod> -c storage-initializer`) | all files of the revision, including `mtp.safetensors` and `tiktoken/tokenizer.model`, end up in `/mnt/models`; TLS to the endpoint succeeds |
| 1 | Pod starts with the upstream image under the `restricted-v2` SCC (random UID, `HOME=/home`) | `Ready` within the 30-minute startup budget; no permission errors for caches |
| 2 | Startup log | vLLM 0.35.0, `tokenizer_mode='inkling'`, Hopper expert kernels, DSpark drafter loaded |
| 3 | KV cache size at `--max-model-len=262144` | several full-length sessions fit; adjust the length if not |
| 4 | DSpark acceptance rate with real agent prompts (`vllm:spec_decode_*` metrics) | clearly above zero; otherwise remove `--speculative-config` |
| 5 | Streamed chat completion with `stream_options.include_usage` through MaaS | final chunk contains `usage`; token limits apply |
| 6 | Tool calling and multi-step tool use, streamed and not streamed | valid `tool_calls`; reasoning in the `reasoning` field |
| 7 | Image input through the chat completions API | answer refers to the image content |
| 8 | Decode speed and latency with GuideLLM (stage 08) | baseline numbers for comparison with the other models |
