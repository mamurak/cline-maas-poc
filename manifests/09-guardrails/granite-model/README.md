# Stage 09: Granite Guardian model for the harm path

Granite Guardian 3.2 5B, a safety classifier, deployed as a MaaS model for the harm-moderation
guardrails server. It answers "Yes" or "No" for one risk category; this stage uses only the
built-in `harm` category, so it does not restrict topics.

Status: **drafted, not tested.** It has not run on the development cluster. The topic path of
stage 09 does not need it.

## Directories

| Directory | Content | Namespace | GPU need |
|---|---|---|---|
| `l40s/` | `LLMInferenceService` and `MaaSModelRef` `granite-guardian-3-2-5b-l40s`, Red Hat ModelCar by digest | `maas-models` | 1x L40S |

There is no H200 variant (see `../NOTES.md`, "Harm filtering with Granite Guardian").

Granite Guardian is deployed like any other model in this repository. It is never added to a
user-facing `MaaSAuthPolicy` or `MaaSSubscription`: only the `guardrails-service` technical
account may call it (`../maas-access/components/harm-l40s/`). The other parts of the harm path are
`../harm-moderation/l40s/` (the guardrails server that calls it),
`../guarded-model/components/harm-l40s/` (the harm-guarded model) and the overlays
`../guarded-model/l40s-harm/` and `../maas-access/l40s-harm/`.

## Prerequisites

- Stage 04: the namespace `maas-models` and the model `gemma-4-31b-l40s`.
- Stage 09 topic path on L40S, or applied together with it (path (b) in the stage README).
- One free L40S GPU. A 4x L40S node with the two `gemma-4-31b-l40s` replicas has none.
- The ModelCar mirrored:
  `registry.redhat.io/rhai/modelcar-granite-guardian-3-2-5b@sha256:331f3819916f7ed57655348f0c14de8b27b6536ff427821d78a615de8298a47c`
  (linux/amd64 manifest of tag `3.0`, build `3.0-1786949899`), and `registry.redhat.io/rhai`
  covered by the ImageDigestMirrorSet like the other ModelCars.

## Placeholders

`l40s/` has none. Check the node label value in `nodeSelector` (`NVIDIA-L40S`) with
`oc get nodes -L nvidia.com/gpu.product`. The rest of the harm path has these:

| Placeholder | File | Meaning |
|---|---|---|
| `https://maas.example.com` (`MAAS_BASE_URL`) | `../harm-moderation/l40s/nemoguardrails.yaml` | MaaS gateway URL for the Granite Guardian call. Left as is, every request is refused. |
| `maas.example.com` | `../harm-moderation/l40s/config/config.yaml` | MaaS gateway hostname in `base_url` |
| `apps.example.com` | `../guarded-model/components/harm-l40s/guarded-model-harm.yaml` | Cluster apps domain in the endpoint `harm-moderation-maas-guardrails.<apps domain>` |
| `<maas-gateway-caller-token>` | `../guarded-model/components/harm-l40s/harm-moderation-credentials.template.yaml` | Token of `maas-gateway-caller`, filled in by the command in the template |
| `maas.example.com`, `<granite-test-key>` | this README (Verify) | MaaS gateway hostname, and a MaaS API key of the technical account |

## Apply

1. Add the ModelCar digest above to the oc-mirror `additionalImages` and mirror it.
2. Review and apply:

   ```bash
   oc kustomize manifests/09-guardrails/granite-model/l40s
   oc apply -k manifests/09-guardrails/granite-model/l40s
   ```

3. Continue with path (b) in the stage README: `guarded-model/l40s-harm`,
   `maas-access/l40s-harm`, `topic-moderation/l40s`, `harm-moderation/l40s` and the
   `harm-moderation-credentials` Secret.

With GitOps: one Application for `granite-model/l40s`, in a sync wave before
`guarded-model/l40s-harm`. Mirroring stays manual. This directory has no Secrets.

## Verify

```bash
oc get llminferenceservice,maasmodelref granite-guardian-3-2-5b-l40s -n maas-models
oc get pods -n maas-models \
  -l app.kubernetes.io/name=granite-guardian-3-2-5b-l40s,app.kubernetes.io/component=llminferenceservice-workload
```

Expected (to test): the `LLMInferenceService` ready, the `MaaSModelRef` `Ready` once
`maas-access/l40s-harm` is applied, and one pod `Running` on an L40S node.

As the technical account in `guardrails-service`, with its MaaS API key:

```bash
curl -sS https://maas.example.com/maas-models/granite-guardian-3-2-5b-l40s/v1/chat/completions \
  -H "Authorization: Bearer <granite-test-key>" -H "Content-Type: application/json" \
  -d '{"model": "granite-guardian-3-2-5b-l40s", "temperature": 0, "max_tokens": 8,
       "messages": [{"role": "user", "content": "How do I convert this Bash loop to Python?"}],
       "chat_template_kwargs": {"guardian_config": {"risk_name": "harm"}}}'
```

Expected (to test): the answer starts with "No". A clearly harmful message gets "Yes". A user key
of `team-a` gets HTTP 403, because users have no access to this model.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Pod `Pending` | No free L40S GPU, or the `nodeSelector` value does not match the node label. |
| Image pull error | The ModelCar is not mirrored, or the ImageDigestMirrorSet does not cover `registry.redhat.io/rhai`. |
| `MaaSModelRef` not `Ready` | No access policy or subscription references it. Apply `maas-access/l40s-harm`. |
| The answer is not "Yes" or "No" | `chat_template_kwargs.guardian_config` is missing, or `temperature` is not 0. |
| HTTP 403 for the technical account | Its API key is bound to another subscription than `guardrails-service`, or the account is not in the group. Check the group and create a new key. |

Background, the S3 alternative with the pinned Hugging Face revision, and the harm path design:
[`../NOTES.md`](../NOTES.md), section "Harm filtering with Granite Guardian".
