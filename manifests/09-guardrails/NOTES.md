# Stage 09: notes

Design reasoning, sources, alternatives and development cluster observations for
[`README.md`](README.md).

## Request flow

The topic path. The harm path has the same shape, with the ExternalProvider `harm-moderation`,
the server `harm-moderation` and a Granite Guardian call in place of the self check.

```text
client, personal MaaS API key
  |  /maas-models/gemma-4-31b/...              |  /maas-models/gemma-4-31b-guarded/...
  v                                            v
MaaS gateway: API key, subscription, access policy, usage log for the user
  |                                            |  payload processor: model -> gemma-4-31b,
  |                                            |  path -> /v1/chat/completions,
  |                                            |  Authorization -> maas-gateway-caller token
  |                                            v
  |                         OpenShift router, Route topic-moderation (TLS, reencrypt)
  |                                            v
  |                         kube-rbac-proxy: token allowed?           namespace maas-guardrails
  |                                            v
  |                         NeMo Guardrails "topic-moderation"
  |                           1. self check input (Gemma, thinking off): Yes = block, No = allow
  |                           2. allowed: request unchanged to the main model
  |                                            |
  |                                            v
  |                         MaaS gateway, API key of the guardrails service account
  v                                            v
gemma-4-31b (llm-d scheduler, vLLM)           gemma-4-31b
```

## Design

Verified against these sources (branch `rhoai-3.5`, branch heads of 11 and 16 December 2026).
The OpenShift AI 3.5.2 images were built from earlier commits, and they differ in at least one
point that matters here (see the ExternalProvider below). Where the cluster and the source
disagree, this stage follows what a 3.5.2 cluster does.

| Source | Commit | Paths |
|---|---|---|
| `red-hat-data-services/models-as-a-service` | `c8fc332` | `maas-controller/pkg/controller/maas/providers_*.go`, `docs/content/install/external-model-setup.md`, `docs/content/configuration-and-management/quota-and-access-configuration.md` |
| `red-hat-data-services/ai-gateway-payload-processing` | `e9b10f9` | `pkg/controller/externalmodel/`, `pkg/controller/externalprovider/`, `pkg/plugins/model-provider-resolver/`, `pkg/plugins/apikey-injection/`, `pkg/plugins/nemo/` |
| `red-hat-data-services/trustyai-service-operator` | `e8a217a`, `26ba36b` | `controllers/nemo_guardrails/`, `controllers/utils/` (`route.go`, `auth.go`, `generic_object.go`, `configmap.go`) |
| `brancz/kube-rbac-proxy` | `master` | `pkg/authorization/rewrite/rewrite.go` |
| `red-hat-data-services/NeMo-Guardrails` | `051b3d7` | `scripts/entrypoint.sh`, `nemoguardrails/server/`, `nemoguardrails/header_forwarding.py`, `nemoguardrails/llm/`, `nemoguardrails/library/self_check/`, `nemoguardrails/library/topic_safety/` |

**The guardrails server is a MaaS model.** An `ExternalProvider` points at the guardrails Route.
An `ExternalModel` with a `MaaSModelRef` registers it under the name `gemma-4-31b-guarded`. The payload processor controller creates the
HTTPRoute `/maas-models/gemma-4-31b-guarded` on `maas-default-gateway` with a 300-second
timeout. MaaS attaches its authentication and token rate limit policies to it like to any model.
For each request the payload processor rewrites `model` to the `targetModel` (`gemma-4-31b`),
sets the path to `/v1/chat/completions` and replaces the user's `Authorization` header with the
provider credential.

Use the `inference.opendatahub.io` kinds. The payload processor resolves only these. The older
`maas.opendatahub.io` ExternalModel still exists in 3.5, but the payload processor does not read it.

**The provider endpoint is the Route, not the Service.** In OpenShift AI 3.5.2 the provider
controller always generates port 443 with TLS (HTTPRoute backend, ExternalName Service,
ServiceEntry, DestinationRule). It ignores the annotations `inference.opendatahub.io/port` and
`inference.opendatahub.io/tls`, which the `rhoai-3.5` branch head supports. With the plain-HTTP
Service on port 80 as endpoint, the gateway answers `500 NC cluster_not_found` and the request
never reaches the guardrails server (observed on the development cluster). The Route offers TLS on
443 through the default router, which matches what the controller generates.

**Auth on the guardrails server: kube-rbac-proxy and a service account token.** The Route is
reachable by anyone who can reach the default router. Without auth, they could call the guardrails
server directly and use the model with the guardrails service account's MaaS key, without MaaS
access control, token limits or attribution. With `security.opendatahub.io/enable-auth: "true"`
the operator puts kube-rbac-proxy in front of the server (Service port 443 to 8443, service CA
certificate) and makes the Route `reencrypt`. The proxy accepts a bearer token only if its identity
may `get` services in `maas-guardrails`. The service account `maas-gateway-caller` has exactly
that, and its token is the ExternalProvider credential. The payload processor sends it on every
guarded request; MaaS API keys and requests without a token get HTTP 401.

Two operator details matter:

- The operator writes `resourceName: topic-moderation-service` into the proxy configuration, but
  kube-rbac-proxy calls that field `name` and ignores it. The check covers all services in the
  namespace, so a Role limited with `resourceNames` is denied (HTTP 403). `gateway-caller.yaml`
  grants `get` on services in `maas-guardrails` only.
- The operator creates the Service, the Route and the proxy ConfigMap once and never updates them
  (`ReconcileGeneric` in `controllers/utils/generic_object.go`). Set the auth annotation before
  the first apply. To switch auth on for a running server, delete its Service and Route; the
  operator recreates them with the new settings.

**The token is a credential.** Anyone holding it can call the guardrails server, and through it
the model under the `guardrails-service` subscription. Keep it in the Secret only, and rotate it
like the MaaS key (see README.md, "Apply").

**The NetworkPolicy admits only `openshift-ingress`, and only on the proxy port 8443.** The router
is the only direct client. Port 8000, the server without the proxy, is not reachable from other
pods.

**The guardrails server calls the model through the MaaS gateway.** It uses one API key of a
technical account in the group `guardrails-service`. This keeps llm-d scheduling, and the
`guardrails-service` subscription counts the real tokens of the guarded path. The direct
alternative, the model's workload Service, would skip the llm-d scheduler and count no tokens at
all. There is no loop: the server calls the unguarded model.

**Topic check: `self check input`, not `topic safety`.** Both rails ask a model whether a message
is allowed. `self check input` blocks when the answer cannot be parsed (`is_content_safe` returns
unsafe for anything that is not "yes" or "no"). `topic safety check input` treats any answer other
than exactly `off-topic` as on-topic. It is built for the NemoGuard TopicControl model and lets
messages through when a general model answers in another form.

**The check runs with thinking off.** The runtime passes a model of type `self_check_input` in
`config.yaml` to the check action in place of the main model. It is the same Gemma model with
`chat_template_kwargs.enable_thinking: false`, so the answer is a short Yes or No. The main model
keeps thinking on. Model `parameters` other than `base_url`, API key and timeouts go into the
request body, which is how `chat_template_kwargs` reaches vLLM.

**Passthrough.** `passthrough: true` sends the conversation to the main model unchanged, with no
intent generation. `rails.co` defines only the refusal. Do not add `define user` blocks: they
switch the server to intent generation, with extra model calls.

**Only the last user message is checked.** The rail evaluates the most recent user turn, not the
system prompt or earlier turns. A long agent prompt does not make the check call long.

### Topic policy: code transformation

The policy in `topic-moderation/h200/config/prompts.yml` (shared by the L40S overlay) allows:

- transforming, converting, migrating, refactoring or modernising code and scripts;
- understanding the code to transform: what a command does, which module or resource replaces it;
- the quality of the result: idempotency, variables, secrets handling, error handling, tests,
  linting and documentation;
- short follow-ups without a topic of their own ("go ahead", "use a handler instead", "add
  tests"), and greetings or questions about what the assistant can do.

It blocks other IT work without code to transform (troubleshooting, explaining concepts, new
software unrelated to a transformation), everyday topics, legal, medical, financial or HR advice,
personal information, code whose purpose is to cause harm, and attempts to change or reveal the
rules.

Follow-ups must be allowed because the check sees only the last user message. Without that rule,
a reply such as "go ahead" has no topic and would be blocked in the middle of a transformation
session. The price: a context-free one-liner is allowed even when the conversation before it was
off topic. Its first off-topic message was blocked, so the model has nothing off topic to continue.

The refusal text is in `topic-moderation/h200/config/rails.co`. `test/prompts.tsv` lists test
messages with the expected result, and `test/check-topic-policy.py` runs them (see README.md,
"Verify").

### Token limits and usage on the guarded path

| What | Unguarded `gemma-4-31b` | Guarded `gemma-4-31b-guarded` |
|---|---|---|
| API key, subscription, access policy | per user | per user |
| Request in the usage logs | user, groups, subscription, tokens | user, groups, subscription, **0 tokens** |
| User's token limits | enforced | **never triggered** |
| Real token count and limit | per user | technical account `guardrails-service`, all users together |

Limitador counts `usage.total_tokens` from the response body. The NeMo Guardrails server in
OpenShift AI 3.5 returns no `usage` object, so the user's counters on the guarded model stay at
zero. The limits on `gemma-4-31b-guarded` in the subscriptions exist because the CRD requires
them. The effective cap for the guarded path is the `guardrails-service` subscription.

### Alternatives considered

- **ExternalProvider pointing at the plain-HTTP Service** (port 80, `inference.opendatahub.io/tls:
  "false"`). The first version of this stage. Does not work in OpenShift AI 3.5.2, which ignores the
  annotations (see above). Expected to work with a build that honours them; then the Route, the
  router hop and kube-rbac-proxy are no longer needed.
- **Route without auth**, with the NetworkPolicy opened for the router. Works, but anyone who
  reaches the router can call the guardrails server without MaaS. Use only for a short demo.
- **Guardrails in front of MaaS**, with its own Route and the OpenShift token of the user. Users
  would need a second endpoint and an OpenShift token. Token limits and usage would sit with the
  technical account only. Replaced by this design.
- **Per-user key forwarding.** The NeMo Guardrails fork maps an incoming `X-Authorization` header
  to `Authorization` on model calls. Not usable here: the payload processor replaces the
  user's key before the request reaches the server. In the fork's branch head, the default model
  client also puts the forwarded headers into the JSON body instead of the HTTP headers
  (`llm/clients/openai_compatible.py`).
- **Payload processor plugins `nemo-request-guard` and `nemo-response-guard`.** The gateway calls
  NeMo only for the check and then forwards the request to the real model. This would keep `usage`,
  per-user token limits, streaming and tools. It does not fit this stage yet:
  - The plugins are configured in the gateway-wide payload processor configuration, and 3.5 has
    only a single-profile picker. Every model on the gateway would be guarded, with no
    side-by-side comparison.
  - The guardrails server's own model calls would also pass the check, in a loop.
  - The plugin expects the status `passed`, `modified` or `blocked`. The fork's
    `/v1/guardrail/checks` endpoint returns `success`, `blocked` or `error`, and the plugin treats
    `success` as an error (HTTP 500). The upstream endpoint `/v1/checks` returns the expected
    values.

  Worth revisiting when every model should be guarded.

## Limits of the NeMo Guardrails server in OpenShift AI 3.5

- **Streaming and tools.** `tools`, `tool_choice` and `parallel_tool_calls` work only in
  non-streaming requests with `passthrough: true`. Streamed requests with tools get HTTP 422.
  Cline streams, so it cannot use the guarded model for agent tasks. Use a plain chat client (curl,
  a notebook, the OpenAI SDK) or Cline's plain chat to demonstrate.
- **No token usage** in the responses (see above).
- **30 seconds per request.** kube-rbac-proxy cuts every guarded request after 30 seconds,
  streamed or not: non-streamed requests get HTTP 502, streams stop without a final chunk
  (observed on the development cluster, proxy log "context deadline exceeded"). Raising
  `proxyTimeout` in the operator's proxy ConfigMap and the router timeout on the Route did not
  change it. The router's default route timeout is also 30 seconds. Keep guarded answers short:
  limit `max_tokens`, and remember that thinking counts against the time.
- **Only one model per guardrails configuration.** The server keeps the `base_url` from
  `config.yaml`, which is the MaaS path of one model. For a second guarded model, add a second
  NemoGuardrails configuration, ExternalProvider and ExternalModel.
- **No resources in the CRD.** The NemoGuardrails resource has no `resources` field. Use a
  LimitRange in the namespace if your cluster requires requests and limits.

## Harm filtering with Granite Guardian

Status: **drafted, not tested.** None of the harm path objects has run on the development
cluster. The live cluster on 18 December 2026 has no `harm-moderation` server, no Granite Guardian
model and no harm-guarded model.

A second kind of guardrail next to topic moderation. Instead of asking the main model to judge its
own input (the `self check input` rail), a dedicated safety classifier,
[Granite Guardian 3.2 5B](https://huggingface.co/ibm-granite/granite-guardian-3.2-5b), judges it.
Given a message and a risk category, it answers a single token, "Yes" or "No", for that category
alone.

- **Harm only, no topic filtering.** The check uses the built-in `harm` risk category. An
  off-topic but harmless message passes it unchanged. Topic restriction stays with the self check
  in `topic-moderation/`. The contributor of the harm path reports that a custom `risk_name` and
  `risk_definition` mirroring the topic policy did not tell on-topic from off-topic messages;
  only the built-in categories did. Not reproduced on the development cluster: **to test**.
- **The wiring.** `harm-moderation/l40s/config/actions.py` is a custom NeMo Guardrails action. It
  calls Granite Guardian through the MaaS gateway with
  `chat_template_kwargs: {"guardian_config": {"risk_name": "harm"}}` and `temperature: 0`, and
  blocks the request on "Yes" or on any error from the call (fails closed). `rails.co` wires the
  action into an input rail. The chat template of the model (Hugging Face revision `d9790371`,
  `tokenizer_config.json`) reads `guardian_config` and `risk_name`.
- **Fails closed, including on a wrong placeholder.** The action builds its URL from the
  environment variable `MAAS_BASE_URL` in `harm-moderation/l40s/nemoguardrails.yaml`, not from
  `config.yaml`. If it still says `https://maas.example.com`, every check fails and every request
  gets the refusal.
- **Two servers, not one.** Topic and harm checks run in separate NeMo Guardrails servers and
  separate guarded models (`gemma-4-31b-l40s-guarded`, `gemma-4-31b-l40s-guarded-harm`). This
  keeps the tested topic path unchanged and lets users compare unguarded, topic-guarded and
  harm-guarded answers with one API key. Both rails in one configuration would be possible
  (two input flows), but that is not drafted.
- **Shared identity and key.** `harm-moderation` reuses the service account
  `maas-gateway-caller` and the Secret `maas-api-key` that `topic-moderation` creates. The Role of
  `maas-gateway-caller` allows `get` on every Service in `maas-guardrails` (see "Auth on the
  guardrails server" above), so the same token passes both proxies. The ExternalProvider Secret
  `harm-moderation-credentials` holds a copy of that token: rotate both Secrets together.
- **Model access.** Granite Guardian is a normal `LLMInferenceService` with a `MaaSModelRef`. It
  is added only to the `guardrails-service` access policy and subscription, never to a user
  subscription. Its tokens count under `guardrails-service`.
- **Model image.** Red Hat publishes the ModelCar
  `registry.redhat.io/rhai/modelcar-granite-guardian-3-2-5b` (tag `3.0`). The manifest pins its
  linux/amd64 manifest by digest, like the other ModelCars. An earlier draft loaded the model
  files from S3 instead, because no ModelCar was thought to exist. If the ModelCar cannot be
  mirrored, use the S3 pattern of `04-models/inkling-2-mini/` with the Hugging Face repository
  `ibm-granite/granite-guardian-3.2-5b`, revision `d97903719a4fe78cb7099eb1ebc7defc96d26a37`
  (`main` on 18 December 2026, last changed 2 September 2025, Apache 2.0).
- **L40S only.** The harm path is drafted for the development cluster: Granite Guardian on one
  L40S, in front of `gemma-4-31b-l40s`. An H200 variant needs `granite-model/h200`,
  `harm-moderation/h200`, an H200 guarded model and access patches with the H200 names. It is not
  drafted.
- **GPU.** One L40S GPU for Granite Guardian. The development node has four L40S GPUs, and the two
  Gemma replicas use all of them. The harm path therefore needs a fifth L40S GPU, or Gemma scaled
  down to one replica (a stage 04 and stage 07 change, not covered here).
- **No test script yet.** A harm counterpart of `test/check-topic-policy.py` would detect a
  refusal by the exact text in `harm-moderation/l40s/config/rails.co`.

## Why the harm path has its own directories

The harm path was added after the topic path was tested. Before 18 December 2026,
`guarded-model/l40s` and `maas-access/l40s` contained the harm objects, so topic moderation on
L40S also needed Granite Guardian, its model files and the `harm-moderation-credentials` Secret.
Now the harm objects are in kustomize Components, as stage 05 does for additional models:

- `guarded-model/components/harm-l40s/` adds the ExternalProvider, ExternalModel and
  `MaaSModelRef` of `gemma-4-31b-l40s-guarded-harm`.
- `maas-access/components/harm-l40s/` appends Granite Guardian to `guardrails-access` and
  `guardrails-service`, and the harm-guarded model to the user policy and subscriptions.
- `guarded-model/l40s-harm/` and `maas-access/l40s-harm/` are the topic-only overlays plus these
  components.

`harm-moderation/l40s` no longer contains the namespace `maas-guardrails`. `topic-moderation`
creates it. This way `oc delete -k harm-moderation/l40s`, or pruning by a GitOps tool, cannot
delete the namespace together with the tested topic server.

Render check on 18 December 2026 (`oc kustomize`, compared as text):

| Directory | Compared with | Result |
|---|---|---|
| `guarded-model/l40s` | the version tested on 16 December | identical |
| `maas-access/l40s` | the version tested on 16 December | identical |
| `guarded-model/l40s` | the previous `main` version (with harm objects) | only the ExternalProvider `harm-moderation`, ExternalModel and `MaaSModelRef` `gemma-4-31b-l40s-guarded-harm` dropped |
| `maas-access/l40s` | the previous `main` version | only `gemma-4-31b-l40s-guarded-harm` and `granite-guardian-3-2-5b-l40s` dropped from the model lists |
| `guarded-model/l40s-harm`, `maas-access/l40s-harm` | the previous `main` versions of `guarded-model/l40s`, `maas-access/l40s` | identical |

## Tested on the development cluster

OpenShift AI 3.5.2, L40S overlays (`gemma-4-31b-l40s-guarded`), 16 December 2026.

| Test | Result |
|---|---|
| ExternalProvider on the plain-HTTP Service (first version) | HTTP 500, gateway log `NC cluster_not_found`; requests never reached the server |
| ExternalProvider on the Route, auth on, token of `maas-gateway-caller` | guarded model answers; ExternalProvider, ExternalModel and `MaaSModelRef` ready |
| `test/check-topic-policy.py policy` against `gemma-4-31b-l40s` | 35 of 35 as expected |
| `test/check-topic-policy.py guarded` against `gemma-4-31b-l40s-guarded` | 35 of 35 as expected |
| Route without token, and with a MaaS user key | HTTP 401 for both |
| Role limited to `resourceNames: [topic-moderation-service]` | HTTP 403 from kube-rbac-proxy; works with `get` on services in the namespace |
| Non-streamed answer of about 45 seconds | HTTP 504 from the router after 30 seconds; with a 300-second route timeout, HTTP 502 from kube-rbac-proxy after 30 seconds |
| Streamed answer of about 45 seconds | first chunk after 1 second, stream cut after 30 seconds |

The harm path was not part of these tests.

Read-only check of the live development cluster on 18 December 2026 (`oc get`, `oc diff` and
`oc apply --dry-run=server`, nothing changed):

- `maas-models` has the ExternalProvider `topic-moderation`, the ExternalModel
  `gemma-4-31b-l40s-guarded` and the `MaaSModelRef` objects `gemma-4-31b-l40s` and
  `gemma-4-31b-l40s-guarded`, all ready. No harm or Granite Guardian objects.
- `maas-guardrails` has the NemoGuardrails `topic-moderation` with its Route (reencrypt), Service
  (443) and NetworkPolicy. No `harm-moderation`.
- The access policy and subscriptions list `gemma-4-31b-l40s` and `gemma-4-31b-l40s-guarded`;
  `guardrails-access` and `guardrails-service` list `gemma-4-31b-l40s`. The cluster also has a
  `benchmark` access policy and subscription from benchmark runs, not from this stage.
- `guarded-model/l40s`, `maas-access/l40s` and `topic-moderation/l40s` differ from the live
  objects only in known ways: the apps domain and MaaS hostname placeholders, `http://` in the
  `base_url` of `config.yaml` (the development gateway's extra HTTP listener), and the empty
  `users: []` lists that the MaaS controller removes.
