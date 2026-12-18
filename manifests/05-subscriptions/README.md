# Stage 05: Access and subscriptions

Who may call which model, and with how many tokens. A user needs a **MaaSAuthPolicy** whose
subjects include one of the user's groups (access) and a **MaaSSubscription** owned by one of the
user's groups (token quota).

Status: **drafted**. `l40s/` tested on the development cluster (11 December 2026). The other
directories build and pass a server-side dry run; they are not tested on a cluster.

| Object | Groups | Token limits per user and model | Priority |
|---|---|---|---|
| MaaSAuthPolicy `coding-assistant-access` | `admins`, `team-a`, `team-b` | | |
| MaaSSubscription `admins` | `admins` | 2,000,000 per minute, 100,000,000 per 24 hours | 300 |
| MaaSSubscription `team-a` | `team-a` | 500,000 per minute, 20,000,000 per 24 hours | 200 |
| MaaSSubscription `team-b` | `team-b` | 200,000 per minute, 5,000,000 per 24 hours | 100 |

The limits are examples. Size them to the number of users and the GPU capacity.

## Directories

Apply exactly one directory. All of them create the same four objects with the same names, so
each one replaces the others. Stage 05 needs no GPU itself; the GPU column shows what the matching
stage 04 directory needs.

| Directory | Models | Matching stage 04 directory | GPUs (stage 04) |
|---|---|---|---|
| `h200/` | `gemma-4-31b`, `gpt-oss-120b` | `04-models/h200/` | 2x H200 (1 per model) |
| `l40s/` | `gemma-4-31b-l40s` (overlay of `h200/`) | `04-models/l40s/gemma-4-31b/` | 4x L40S on one node (2 replicas, 2 GPUs each) |
| `h200-l40s/` | `gemma-4-31b`, `gemma-4-31b-l40s` (overlay of `h200/`) | `04-models/h200-l40s/` | 1x H200 and 2x L40S |
| `h200-inkling-2-mini/` | `gemma-4-31b`, `gpt-oss-120b`, `inkling-2-mini` (overlay of `h200/`) | `04-models/h200/` and `04-models/inkling-2-mini/` | 3x H200 |
| `h200-nemotron-3-5-super-vl/` | `gemma-4-31b`, `gpt-oss-120b`, `nemotron-3-5-super-vl` (overlay of `h200/`) | `04-models/h200/` and `04-models/nemotron-3-5-super-vl/` | 3x H200 |
| `components/<model>/` | one kustomize Component per additional model; not applied alone | | |

Each component appends its model to the access policy and to every subscription. To serve
several additional models, write an overlay of `h200/` that lists all their components.

`l40s/` and `h200-l40s/` patch the model list of `h200/` by position. JSON patch `test`
operations stop the build if the order in `h200/` changes, so the wrong model is never renamed or
dropped silently. Keep Gemma first and gpt-oss second in `h200/`.

**Stage 09 overwrites this stage.** The `09-guardrails/maas-access/*` directories include these
objects (same names) and add the guarded models. Once guardrails are in use, apply the matching
`maas-access` directory instead of a stage 05 directory: applying stage 05 again removes the
guarded models from the access policy and the subscriptions. With GitOps, let only one
Application manage these objects.

| Stage 05 directory in use | Apply instead, once guardrails are in use |
|---|---|
| `h200/` | `09-guardrails/maas-access/h200/` |
| `l40s/` | `09-guardrails/maas-access/l40s/` (topic moderation) or `09-guardrails/maas-access/l40s-harm/` (topic plus harm moderation) |
| `h200-l40s/`, `h200-<model>/` | no matching directory yet: write an overlay of `09-guardrails/maas-access/h200/` that adds the same changes (for example the stage 05 component) |

## Prerequisites

- Stage 02: the groups `admins`, `team-a` and `team-b` exist in OpenShift (synced from the
  directory) and the users are members.
- Stage 03: MaaS is installed; the namespace `models-as-a-service` exists.
- Stage 04: the `MaaSModelRef` objects exist in `maas-models` with the names used here.

## Placeholders

| Placeholder | File | Meaning |
|---|---|---|
| `admins`, `team-a`, `team-b` | `h200/access-policy.yaml`, `h200/subscriptions.yaml` | Group names. Replace with the groups synced from your directory. |
| token limits, `priority`, `costCenter` | `h200/subscriptions.yaml`, `components/*/kustomization.yaml` | Example values. Size the limits to users and GPU capacity; keep every priority distinct. |
| `maas.example.com` | this README (Verify) | Your MaaS gateway hostname. Not used in the manifests. |

## Apply

Manually:

1. Review the rendered objects: `oc kustomize manifests/05-subscriptions/<directory>`.
2. Apply: `oc apply -k manifests/05-subscriptions/<directory>`.

With GitOps (for example an Argo CD Application per stage):

1. Point the stage 05 Application at the same directory you would apply by hand. The stage has no
   Secrets and no manual steps.
2. Sync it after the stage 04 Application, for example with a later sync wave: the
   `MaaSModelRef` objects must exist for the models to become `Ready`.
3. When you add stage 09, change the path of this Application to the matching `maas-access`
   directory (table above) instead of adding a second Application for the same objects.

## Verify

Read-only checks:

```bash
oc get maasauthpolicy,maassubscription -n models-as-a-service
oc get maasmodelref -n maas-models
oc get tokenratelimitpolicy -n maas-models \
  -o jsonpath='{range .items[*].spec.limits.*}{.rates}{"  "}{.when[0].predicate}{"\n"}{end}'
```

Expected: all objects in phase `Active`, the models `Ready`, and one limit per subscription in
each `TokenRateLimitPolicy`.

Test per group. As a member of each group (for example in the OpenShift AI dashboard, or with the
user's OpenShift token against `https://maas.example.com/maas-api/v1/api-keys`):

1. Create an API key. Expected: the key is bound to the group's subscription.
2. `GET https://maas.example.com/v1/models` with the key. Expected: the models of the
   subscription.
3. Send a chat completion. Expected: HTTP 200, and the usage log shows the user, the groups and
   the subscription.
4. A user in none of the groups. Expected: creating an API key fails with `invalid_subscription`
   ("Unable to resolve a subscription for this API key"), and a request with the user's
   OpenShift token returns HTTP 403 ("no matching subscription found for user").
5. Exceed a limit, for example with a temporary subscription with a small limit owned by one test
   user and a higher priority. Expected: HTTP 429 until the window ends.

Tokens are counted when a response completes, and a request is refused only once the counter is
over the limit. A user can therefore exceed a limit by the tokens of one request; with a coding
agent, one request can be tens of thousands of tokens.

To test: `h200/`, `h200-l40s/`, `h200-inkling-2-mini/` and `h200-nemotron-3-5-super-vl/` on a
cluster with the matching models. Expected: the same results as for `l40s/` (see `NOTES.md`).

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `oc kustomize` fails with `testing value /spec/modelRefs/... failed` | The model order in `h200/` changed. Restore it (Gemma first, gpt-oss second) or adjust the patches in `l40s/` or `h200-l40s/`. |
| A `MaaSModelRef` stays not `Ready` | No access policy or no subscription references it. Check the model names against stage 04. |
| Subscription condition `SpecPriorityDuplicate` | Two subscriptions have the same priority. Give each a distinct value. |
| API key creation fails with `invalid_subscription` | The user is in none of the owner groups. Check the group membership (stage 02). |
| A user keeps old access after a group change | API keys keep the groups from creation time. Create a new key. |
| Guarded models disappeared from `/v1/models` | Stage 05 was applied after stage 09. Apply the matching `09-guardrails/maas-access` directory. |
| Validation error: `tokenRateLimits` required | OpenShift AI 3.5.2 requires limits for every model; there is no unlimited option. |

Design notes, sources and development cluster observations: [`NOTES.md`](NOTES.md).
