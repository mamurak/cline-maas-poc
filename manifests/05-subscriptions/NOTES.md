# Stage 05: notes

Design reasoning and observations for [`README.md`](README.md).

## How it works

Verified against `red-hat-data-services/models-as-a-service`, branch `rhoai-3.5`, and on the
development cluster (OpenShift AI 3.5.2):

- **Token limits count per user.** The controller creates one Kuadrant `TokenRateLimitPolicy` per
  model. Its counters key on the subscription and the user ID, so every member of `team-a` has
  their own 500,000 tokens per minute. Prompt and completion tokens both count. Source:
  `maas-controller/pkg/controller/maas/ratetier.go` (`buildGroupedLimits`).
- **An API key is bound to one subscription** when it is created. Without an explicit choice,
  `maas-api` picks the highest priority subscription the user's groups can access. Give every
  subscription a distinct priority; a tie sets the `SpecPriorityDuplicate` condition.
- **API keys keep the groups from creation time.** After a group change, the user needs a new key.
  Source: `docs/content/concepts/api-key-authentication.md`.
- **No unlimited option in 3.5.2.** The installed CRD requires `tokenRateLimits` for every model;
  the `unlimited` field in the current branch is newer than OpenShift AI 3.5.2. The `admins`
  subscription therefore has high limits instead.
- **Showback.** `tokenMetadata.costCenter` appears as the `cost_center` label on the MaaS metrics.
  The usage logs (stage 06) carry the subscription name per request.
- The `MaaSModelRef` of a model becomes `Ready` only when an access policy and a subscription
  reference it.

## Why the overlays patch by position

The overlays reuse the objects of `h200/` and change only the model list. JSON patches address
list entries by index, so `l40s/` and `h200-l40s/` depend on the order in `h200/`. Each index-based
`replace` or `remove` is preceded by a `test` operation on the expected model name. If the order
changes, `oc kustomize` fails instead of renaming or removing the wrong model. The components for
additional models append with `/spec/modelRefs/-` and need no test.

## Observed on the development cluster

On 11 December 2026 `l40s/` was applied unchanged, with htpasswd test users in groups created by
hand (see the development cluster reference):

- All subscriptions and the access policy became `Active`, with the limits above in the
  `TokenRateLimitPolicy` of `gemma-4-31b-l40s`.
- API keys created by `maas-admin`, `user-a1` and `user-b1` were bound to `admins`, `team-a` and
  `team-b`. Each key listed the model and completed a chat request.
- The usage logs showed each request with the user, the groups and the subscription.
- The temporary access policy and subscription for all authenticated users, used to test the
  model before this stage, were then removed. A user in no group got the results of test 4.
- Test 5 with a temporary subscription of 100 tokens per minute: two requests of 52 tokens each
  returned HTTP 200, all further requests HTTP 429. The temporary subscription was removed
  afterwards.

On 18 December 2026 the `test` operations were added to `l40s/`. The rendered output of every
directory is byte for byte the same as before. With the order in `h200/` swapped, `l40s/`,
`h200-l40s/` and stage 09 `maas-access/l40s/` stop with a failed test, as intended.
