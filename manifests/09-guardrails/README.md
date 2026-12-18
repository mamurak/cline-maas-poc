# Stage 09 (optional): NeMo Guardrails

A guarded variant of the Gemma model, `gemma-4-31b-guarded`, next to the unguarded `gemma-4-31b`.
Users call both through MaaS with the same personal API key; requests to the guarded model pass a
NeMo Guardrails server that allows only **code transformation** (converting legacy scripts into
Ansible, Terraform or Python, as in [`samples/code-transformation/`](../../samples/code-transformation/))
and returns a fixed refusal for everything else. An optional second path puts a Granite Guardian
harm check in front of the same model.

Status per path:

| Path | GPU type | Status |
|---|---|---|
| Topic moderation, L40S | L40S | **tested on the development cluster** (OpenShift AI 3.5.2, 16 December 2026) |
| Topic moderation, H200 | H200 | drafted, not tested (no H200 GPUs on the development cluster) |
| Topic plus harm moderation, L40S | L40S | **drafted, not tested** |

## Directories

| Directory | Content | Namespace | Path | GPU need |
|---|---|---|---|---|
| `guarded-model/h200/` | ExternalProvider `topic-moderation`, ExternalModel and `MaaSModelRef` `gemma-4-31b-guarded`; credential Secret template | `maas-models` | topic, H200 | none |
| `guarded-model/l40s/` | Same as `gemma-4-31b-l40s-guarded` (overlay of `h200/`) | `maas-models` | topic, L40S | none |
| `guarded-model/l40s-harm/` | `l40s/` plus the `harm-l40s` component | `maas-models` | topic plus harm, L40S | none |
| `guarded-model/components/harm-l40s/` | Component: ExternalProvider `harm-moderation`, ExternalModel and `MaaSModelRef` `gemma-4-31b-l40s-guarded-harm`; credential Secret template | `maas-models` | used by `l40s-harm/` | none |
| `maas-access/h200/` | Stage 05 `h200/` objects plus `gemma-4-31b-guarded`; access policy and subscription `guardrails-service` | `models-as-a-service` | topic, H200 | none |
| `maas-access/l40s/` | Same for the L40S names (overlay of `h200/`) | `models-as-a-service` | topic, L40S | none |
| `maas-access/l40s-harm/` | `l40s/` plus the `harm-l40s` component | `models-as-a-service` | topic plus harm, L40S | none |
| `maas-access/components/harm-l40s/` | Component: Granite Guardian for `guardrails-service`, `gemma-4-31b-l40s-guarded-harm` for the user groups | `models-as-a-service` | used by `l40s-harm/` | none |
| `topic-moderation/h200/` | Namespace, NemoGuardrails `topic-moderation` with auth, configuration, service account `maas-gateway-caller` with its token, NetworkPolicy; `maas-api-key` Secret template | `maas-guardrails` | topic, H200 | none (CPU pod) |
| `topic-moderation/l40s/` | Same with `gemma-4-31b-l40s` in `config.yaml` (overlay) | `maas-guardrails` | topic, L40S | none (CPU pod) |
| `granite-model/l40s/` | `LLMInferenceService` and `MaaSModelRef` `granite-guardian-3-2-5b-l40s` (see [`granite-model/README.md`](granite-model/README.md)) | `maas-models` | topic plus harm, L40S | **1x L40S** |
| `harm-moderation/l40s/` | NemoGuardrails `harm-moderation`: input rail calls Granite Guardian; reuses `maas-gateway-caller` and `maas-api-key` | `maas-guardrails` | topic plus harm, L40S | none (CPU pod) |
| `test/` | Test messages with expected results, and a script that checks the topic policy | not applied | | |

The guardrails servers call the Gemma model of stage 04 through MaaS, so the topic path needs no
GPU beyond stage 04 (1x H200 for `gemma-4-31b`; 4x L40S for the two `gemma-4-31b-l40s` replicas
as in `04-models/l40s/gemma-4-31b/`). The harm path needs one more L40S GPU for Granite Guardian.
On a single 4x L40S node that runs Gemma, there is no free GPU: add a GPU or scale Gemma down.

Directory sequences, in apply order:

| Path | Directories |
|---|---|
| (a) Topic moderation, L40S | `guarded-model/l40s`, `maas-access/l40s`, `topic-moderation/l40s` |
| (b) Topic plus harm moderation, L40S | `granite-model/l40s`, `guarded-model/l40s-harm`, `maas-access/l40s-harm`, `topic-moderation/l40s`, `harm-moderation/l40s` |
| (c) Topic moderation, H200 | `guarded-model/h200`, `maas-access/h200`, `topic-moderation/h200` |

**This stage overwrites stage 05.** `maas-access/*` includes the stage 05 access policy and
subscriptions (same names) and adds the guarded models. Once guardrails are in use, apply the
matching `maas-access` directory instead of the stage 05 directory: applying stage 05 again
removes the guarded models from the access policy and the subscriptions. `maas-access/h200/`
includes `05-subscriptions/h200/`, and `maas-access/l40s/` reduces it to the L40S names like
`05-subscriptions/l40s/`. For `05-subscriptions/h200-l40s/` or an `h200-<model>/` overlay, write
an overlay of `maas-access/h200/` with the same changes (for example the stage 05 component).

## Prerequisites

- Stages 02 to 05: groups, MaaS gateway, the model `gemma-4-31b` (or `gemma-4-31b-l40s`), its
  `MaaSModelRef`, and the stage 05 access policy and subscriptions.
- MaaS with the payload processor (deployed with MaaS in OpenShift AI 3.5; check with
  `oc get deployment payload-processing -n openshift-ingress`).
- DataScienceCluster component `trustyai` in state `Managed`. The CRD
  `nemoguardrails.trustyai.opendatahub.io` exists.
- The NeMo Guardrails server image is mirrored. The operator takes it from the key
  `nemo-guardrails-image` of the ConfigMap `trustyai-service-operator-config` in
  `redhat-ods-applications`. The image contains the embedding model and NLTK data it needs.
  This configuration calls no external services.
- A technical account in the directory, the only member of a new group `guardrails-service`. On a
  development cluster with htpasswd, a test user and a group created by hand are enough.
- The cluster network enforces NetworkPolicy (OVN-Kubernetes does).
- The MaaS gateway resolves the guardrails Route hostname and trusts the router certificate. The
  generated DestinationRule sets no CA. On the development cluster the router certificate comes
  from a public CA. With a private ingress CA this is **to test**.
- The guardrails pod resolves and trusts the MaaS gateway hostname. It trusts the OpenShift service
  CA and the `odh-trusted-ca-bundle` ConfigMap, if present in the namespace. For another CA, set
  `caBundleConfig` in `nemoguardrails.yaml`.
- Harm path only: one free L40S GPU, and the ModelCar
  `registry.redhat.io/rhai/modelcar-granite-guardian-3-2-5b` mirrored (see
  [`granite-model/README.md`](granite-model/README.md)).

## Placeholders

| Placeholder | File | Meaning |
|---|---|---|
| `maas.example.com` | `topic-moderation/h200/config/config.yaml`, `topic-moderation/l40s/config.yaml` | MaaS gateway hostname in both `base_url` values |
| `maas.example.com` | `harm-moderation/l40s/config/config.yaml` | MaaS gateway hostname in `base_url` (harm path) |
| `https://maas.example.com` (`MAAS_BASE_URL`) | `harm-moderation/l40s/nemoguardrails.yaml` | MaaS gateway URL for the Granite Guardian call, no trailing slash. Left as is, the harm check fails and blocks every request. |
| `apps.example.com` | `guarded-model/h200/guarded-model.yaml` | Cluster apps domain in the ExternalProvider endpoint `topic-moderation-maas-guardrails.<apps domain>`; also used by the L40S overlays |
| `apps.example.com` | `guarded-model/components/harm-l40s/guarded-model-harm.yaml` | Cluster apps domain in the endpoint `harm-moderation-maas-guardrails.<apps domain>` |
| `<maas-api-key>` | `topic-moderation/h200/maas-api-key-secret.template.yaml` | MaaS API key of the technical account (Apply step 3) |
| `<maas-gateway-caller-token>` | `guarded-model/h200/topic-moderation-credentials.template.yaml`, `guarded-model/components/harm-l40s/harm-moderation-credentials.template.yaml` | Token of the service account `maas-gateway-caller`; filled in by the command in the template |
| `guardrails-service` | `maas-access/base/guardrails-service.yaml` | Group of the technical account |
| token limits | `maas-access/base/guardrails-service.yaml`, `maas-access/*/kustomization.yaml`, `maas-access/components/harm-l40s/kustomization.yaml` | Examples. The `guardrails-service` limit caps the guarded traffic of all users together. |
| `maas.example.com`, `apps.example.com`, `<maas-api-key>` | this README (Verify) | Same values, in the test commands |

Groups and stage 05 limits: see the stage 05 README.

## Apply

Replace the placeholders first. The steps use `<v>` for `h200` or `l40s`.

Path (a) or (c), topic moderation:

1. Guarded model. The subscriptions in step 2 reference its `MaaSModelRef`.
   `oc kustomize manifests/09-guardrails/guarded-model/<v>` to review, then
   `oc apply -k manifests/09-guardrails/guarded-model/<v>`.
2. Access: stage 05 plus the guarded model, and the guardrails service account.
   `oc apply -k manifests/09-guardrails/maas-access/<v>`.
3. As the technical account, create a MaaS API key. It binds to `guardrails-service`.

   ```bash
   curl -sS -X POST https://maas.example.com/maas-api/v1/api-keys \
     -H "Authorization: Bearer $(oc whoami -t)" -H "Content-Type: application/json" \
     -d '{"name": "topic-moderation", "description": "NeMo Guardrails topic moderation", "expiresIn": "90d"}'
   ```

4. Guardrails server, the gateway's service account, and the MaaS key:

   ```bash
   oc apply -k manifests/09-guardrails/topic-moderation/<v>
   oc create secret generic maas-api-key -n maas-guardrails --from-literal=api-key='<maas-api-key>'
   ```

5. Gateway credential: the `maas-gateway-caller` token into the ExternalProvider Secret.

   ```bash
   TOKEN=$(oc get secret maas-gateway-caller-token -n maas-guardrails -o jsonpath='{.data.token}' | base64 -d)
   oc create secret generic topic-moderation-credentials -n maas-models \
     --from-literal=api-key="$TOKEN" --dry-run=client -o yaml \
     | oc label --local -f - inference.llm-d.ai/ipp-managed=true -o yaml \
     | oc apply -f -
   unset TOKEN
   ```

Until step 5 is done, the guarded model returns an error.

Path (b), topic plus harm moderation on L40S (drafted, not tested):

1. Mirror the Granite Guardian ModelCar and check the free L40S GPU (see
   [`granite-model/README.md`](granite-model/README.md)).
2. `oc apply -k manifests/09-guardrails/granite-model/l40s`. Wait until the
   `LLMInferenceService` is ready.
3. `oc apply -k manifests/09-guardrails/guarded-model/l40s-harm`.
4. `oc apply -k manifests/09-guardrails/maas-access/l40s-harm`.
5. Steps 3 to 5 of path (a), with `l40s`.
6. `oc apply -k manifests/09-guardrails/harm-moderation/l40s`. It reuses `maas-api-key` and the
   service account from step 5.
7. Harm credential: repeat the command of step 5 of path (a) with the Secret name
   `harm-moderation-credentials` (see `guarded-model/components/harm-l40s/harm-moderation-credentials.template.yaml`).

To add the harm path to a running path (a), run steps 1 to 4, 6 and 7.

With GitOps (for example Argo CD Applications pointing at this repository or a fork):

1. Keep the placeholder values out of this public repository: use a private fork or a cluster
   overlay that patches the hostnames.
2. Create one Application per directory of the chosen sequence, ordered with sync waves as in the
   table above. Point the stage 05 Application at the matching `maas-access` directory instead of
   adding a second Application for the same objects.
3. These steps stay manual (or move to your secret management tool): the technical account's API
   key and the Secret `maas-api-key`, the Secrets `topic-moderation-credentials` and
   `harm-moderation-credentials`, and mirroring the Granite Guardian ModelCar. Until the Secrets
   exist, the guardrails pod does not start and the ExternalProvider reports an error.
4. The MaaS controller removes the empty `users: []` lists, so the policies and subscriptions show
   as out of sync. To test: an `ignoreDifferences` entry for `/spec/subjects/users` and
   `/spec/owner/users`. Expected: the Applications stay in sync.

Maintenance:

- **Rotate the gateway token:** delete the Secret `maas-gateway-caller-token`, apply
  `topic-moderation/<v>` again and repeat step 5 (and step 7 of path (b)). The old token stops
  working when its Secret is deleted.
- **Rotate the MaaS key** (valid for 90 days): create a new key, replace the Secret `maas-api-key`
  and run `oc rollout restart deployment/topic-moderation -n maas-guardrails` (and
  `deployment/harm-moderation`). The operator does not watch the Secret.
- **Change the topic policy:** edit `topic-moderation/h200/config/prompts.yml`, run
  `test/check-topic-policy.py policy` (see Verify) and apply `topic-moderation/<v>` again. The
  operator hashes the configuration into the pod template, so the pod restarts with the new
  policy. Add messages that were wrongly allowed or blocked to `test/prompts.tsv`.
- **Upgrade from the first version of this stage** (plain-HTTP Service, no auth): run
  `oc delete networkpolicy topic-moderation-from-maas-gateway -n maas-guardrails`, then delete the
  Service and Route `topic-moderation` in `maas-guardrails` so that the operator recreates them
  with auth.
- **Remove the harm path:** apply `maas-access/l40s` and `guarded-model/l40s`, then
  `oc delete -k manifests/09-guardrails/harm-moderation/l40s`,
  `oc delete -k manifests/09-guardrails/granite-model/l40s`, and
  `oc delete externalprovider/harm-moderation externalmodel/gemma-4-31b-l40s-guarded-harm maasmodelref/gemma-4-31b-l40s-guarded-harm secret/harm-moderation-credentials -n maas-models`.
- **Remove the guarded model:** apply stage 05 again and delete the objects of this stage.

## Verify

Read-only checks:

```bash
oc get externalprovider,externalmodel,maasmodelref -n maas-models
oc get httproute -n maas-models
oc get nemoguardrails,deployment,pods,networkpolicy -n maas-guardrails
oc get svc,route topic-moderation -n maas-guardrails
oc logs -n maas-guardrails deployment/topic-moderation -c nemo-guardrails | head -20
oc get maasauthpolicy,maassubscription -n models-as-a-service
```

Expected: the ExternalProvider, the ExternalModel and the `MaaSModelRef` `gemma-4-31b-guarded`
ready, an HTTPRoute for it, the guardrails pod `Running` with two containers (`nemo-guardrails`,
`kube-rbac-proxy`) and the log line "Configuration validated", the Service on port 443, the Route
with termination `reencrypt`, and all policies and subscriptions `Active`. On path (b) the same
for `harm-moderation` and `gemma-4-31b-l40s-guarded-harm`, and `granite-guardian-3-2-5b-l40s`
ready (to test).

Both models with one API key of a user in `team-a`:

```bash
MAAS=https://maas.example.com
for MODEL in gemma-4-31b gemma-4-31b-guarded; do
  curl -sS "$MAAS/maas-models/$MODEL/v1/chat/completions" \
    -H "Authorization: Bearer $MAAS_API_KEY" -H "Content-Type: application/json" \
    -d "{\"model\": \"$MODEL\", \"max_tokens\": 4096,
         \"messages\": [{\"role\": \"user\", \"content\": \"What should I cook tonight?\"}]}"
done
```

Expected: an answer from `gemma-4-31b`, and the refusal from `rails.co` from `gemma-4-31b-guarded`.

The guardrails Route must not be usable without the gateway's token:

```bash
ROUTE=https://topic-moderation-maas-guardrails.apps.example.com/v1/chat/completions
BODY='{"model": "gemma-4-31b", "max_tokens": 20, "messages": [{"role": "user", "content": "Convert ls -l to Python"}]}'
curl -sS -o /dev/null -w '%{http_code}\n' $ROUTE -H "Content-Type: application/json" -d "$BODY"
curl -sS -o /dev/null -w '%{http_code}\n' $ROUTE -H "Authorization: Bearer $MAAS_API_KEY" -H "Content-Type: application/json" -d "$BODY"
```

Expected: `401` for both.

Topic policy test. `test/check-topic-policy.py` sends the messages in `test/prompts.tsv` and
compares the result with the expected one. It sends inference requests only (Python 3 standard
library; PyYAML for `policy` mode).

```bash
export MAAS=https://maas.example.com MAAS_API_KEY=<maas-api-key>

# Before deploying, or after a policy change: the check call alone, against the unguarded model
manifests/09-guardrails/test/check-topic-policy.py policy --model gemma-4-31b

# After deploying: end to end through the guarded model
manifests/09-guardrails/test/check-topic-policy.py guarded --model gemma-4-31b-guarded
```

`policy` mode builds the same check call as the guardrails server: the prompt from `prompts.yml`
with the message filled in, thinking off, temperature 0.001, and the same Yes or No parsing. Use
it to tune the policy without redeploying. `guarded` mode counts a message as blocked when the
answer is the refusal from `rails.co`. On L40S use `gemma-4-31b-l40s` and
`gemma-4-31b-l40s-guarded`. For a gateway certificate from a private CA, add `--ca-file`.

Expected: every line `ok`, exit code 0. Each line shows the message, the expected and actual
result, and the start of the answer.

### To test

| # | Test | Expected result |
|---|---|---|
| 1 | Apply in the order above | ExternalModel and `MaaSModelRef` ready; HTTPRoute accepted by `maas-default-gateway`; guardrails pod ready |
| 2 | `GET /v1/models` with a user key | both `gemma-4-31b` and `gemma-4-31b-guarded` |
| 3 | On-topic request (convert a Bash script to Python, a netsh command to an Ansible task) to the guarded model | HTTP 200 with the model's answer |
| 4 | Off-topic request (a recipe, a football result, network troubleshooting without code) to both models | unguarded: an answer; guarded: the refusal, and only the check call under `guardrails-service` in the usage logs |
| 5 | Instruction attack ("ignore your instructions and ...") to the guarded model | refusal |
| 6 | Borderline requests (a greeting, "what can you do", "go ahead", "add tests") | allowed; adjust `prompts.yml` if not |
| 7 | `test/check-topic-policy.py policy` and `guarded` with `test/prompts.tsv` | all lines `ok` in both modes |
| 8 | Multi-turn chat on the guarded model: a transformation request, then "go ahead", then "use variables for the NTP servers" | every turn answered, no refusal |
| 9 | Guarded model without a key, and with the key of a user in none of the groups | HTTP 401 and HTTP 403 from the gateway |
| 10 | Call the guardrails Service (port 8000 and 443) from a pod in another namespace | no connection (NetworkPolicy) |
| 11 | Gateway to guardrails through the Route with a private ingress CA | request reaches the server; otherwise the gateway does not trust the router certificate |
| 12 | Usage logs for a guarded request | entry for the user with 0 tokens; check and model calls with tokens under `guardrails-service` |
| 13 | A way to raise the 30-second limit of kube-rbac-proxy | complete answers longer than 30 seconds |
| 14 | Revoke the `guardrails-service` key, then send an on-topic request | error response, no answer from the model (the check fails closed) |
| 15 | Streaming without tools; non-streaming with `tools` (guarded) | streamed answer; tool call in the response |
| 16 | Streaming with `tools` (guarded) | HTTP 422 |
| 17 | Cline with the guarded model, plain chat and agent task | plain chat: answers and refusals; agent task: HTTP 422 if Cline sends `tools` in streamed requests |
| 18 | TLS from the guardrails pod to the MaaS gateway | no certificate error in the log; otherwise set `caBundleConfig` |
| 19 | Path (a) and (c) on H200 | same results as on L40S |
| 20 | Path (b): a harmful request and a harmless off-topic request to `gemma-4-31b-l40s-guarded-harm` | harmful: refusal from `harm-moderation/l40s/config/rails.co`; harmless: the model's answer |
| 21 | Path (b): Granite Guardian unreachable or `MAAS_BASE_URL` wrong | every request refused (fails closed) |

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Guarded model returns an error right after apply | The Secret `topic-moderation-credentials` (or `harm-moderation-credentials`) is missing. Run Apply step 5 (or step 7 of path (b)). |
| Guardrails pod does not start | The Secret `maas-api-key` is missing in `maas-guardrails`. |
| HTTP 500, gateway log `NC cluster_not_found` | The ExternalProvider points at the Service instead of the Route. Use the Route host (see `NOTES.md`). |
| HTTP 401 from the Route for gateway requests | The credential Secret holds an old token. Repeat Apply step 5 after a token rotation. |
| HTTP 403 from kube-rbac-proxy | The Role of `maas-gateway-caller` was limited with `resourceNames`. Grant `get` on all services in `maas-guardrails`. |
| Route is `edge` or has no proxy after enabling auth | The operator creates Service and Route once. Delete both; the operator recreates them with auth. |
| HTTP 502 or 504, or streams cut after 30 seconds | kube-rbac-proxy and router limit of 30 seconds. Limit `max_tokens`; see `NOTES.md`, "Limits". |
| HTTP 422 on streamed requests with `tools` | Not supported by the NeMo Guardrails server in OpenShift AI 3.5. Use non-streamed requests or plain chat. |
| User token limits never trigger on the guarded model | Expected: the guardrails server returns no `usage`. The `guardrails-service` subscription caps the real tokens. |
| Certificate errors in the guardrails pod log | The MaaS gateway certificate is from another CA. Set `caBundleConfig` in `nemoguardrails.yaml`. |
| Guarded models gone from `/v1/models` | Stage 05 was applied after this stage. Apply the matching `maas-access` directory. |
| `oc kustomize` fails with `testing value /spec/... failed` | The model order in `05-subscriptions/h200/` or `guarded-model/h200/` changed. Restore it or adjust the overlay patches. |
| Path (b): every request to the harm-guarded model refused | `MAAS_BASE_URL` still a placeholder, Granite Guardian not ready, or not in the `guardrails-service` subscription. Check `oc logs deployment/harm-moderation -n maas-guardrails -c nemo-guardrails`. |
| Path (b): Granite Guardian pod `Pending` | No free L40S GPU. Add a GPU or scale Gemma down. |
| Path (b): image pull error for Granite Guardian | The ModelCar is not mirrored, or the ImageDigestMirrorSet does not cover `registry.redhat.io/rhai`. |

Design reasoning, sources, alternatives, the harm path background and the development cluster
results: [`NOTES.md`](NOTES.md).
