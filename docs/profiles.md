# Choose your profile

The stages contain directories for different GPU types. This page lists, per hardware profile,
which directory to apply in each stage and in which order, and which directories replace each
other. Read the README of each stage before you apply it: it has the placeholders, the manual
steps and the checks.

## Profiles at a glance

| | H200 only | Single node with 4x L40S | Mixed H200 and L40S |
|---|---|---|---|
| Models | `gemma-4-31b`, `gpt-oss-120b` (optional: `inkling-2-mini`, `nemotron-3-5-super-vl`) | `gemma-4-31b-l40s` (or `gpt-oss-120b-l40s`, one at a time) | `gemma-4-31b` (H200) and `gemma-4-31b-l40s` (L40S, one replica) |
| GPUs for stage 04 | 2x H200, plus 1x H200 per optional model | 4x L40S | 1x H200 and 2x L40S |
| GPUs during the stage 07 comparison | 3x H200 (`gemma-4-31b` runs 2 replicas) | 4x L40S (no change) | no stage 07 overlay (see below) |
| GPUs for stage 09 | none (topic moderation) | none (topic moderation); one more L40S for harm moderation | no stage 09 overlay (see below) |
| Red Hat validated model configuration | yes (core models) | no | H200 part yes, L40S part no |
| Tested | not tested end to end | tested on the development cluster (stages 04, 05, 07, 08, topic path of 09) | not tested |

GPU counts are GPUs that must be free on nodes with the matching `nvidia.com/gpu.product`
label. The guardrails servers, the scheduler pods and the benchmark jobs run on CPU.

## Platform stages (all profiles)

The platform stages interleave, because MaaS needs the gateway, Connectivity Link and the
database before the DataScienceCluster enables it.

| Step | Stage and directory | Notes |
|---|---|---|
| 1 | [`mirror/`](../mirror/README.md) | Mirror the operators and images with oc-mirror v2, apply the generated mirror sets and CatalogSources |
| 2 | [`scripts/prereq-check.sh`](../scripts/README.md) | Read-only check of the cluster prerequisites |
| 3 | [`00-operators`](../manifests/00-operators/README.md): `catalog-source/` values, `required/` (plus `devspaces/`, and `tempo/` or `metallb/` if needed) | Approve the InstallPlans by hand (manual, also with GitOps) |
| 4 | `00-operators/gpu-instances/` | After every CSV is `Succeeded` |
| 5 | [`01-rhoai`](../manifests/01-rhoai/README.md): `user-workload-monitoring/` (or merge), `dsci/` (or `tracing/`) | |
| 6 | [`03-gateway-maas`](../manifests/03-gateway-maas/README.md): `gateway/<variant>`, `connectivity-link/` | Then the manual Authorino steps after Kuadrant is `Ready` |
| 7 | `03-gateway-maas/maas-db/` (option A or B), `maas-db-config` Secret in both namespaces | Database host as a fully qualified name |
| 8 | `01-rhoai/datasciencecluster/`, `01-rhoai/dashboard/` | Enables MaaS |
| 9 | `03-gateway-maas/maas-telemetry/` | Manual patch after MaaS is ready |
| 10 | [`02-identity`](../manifests/02-identity/README.md): `ldap/` (or patch), `group-sync/`, `auth/` | Groups must exist before stage 05 grants access |
| 11 | [`06-usage-logging`](../manifests/06-usage-logging/README.md): `lokistack/base` (or `custom-ca`), usage logging patch | Optional: `logging-operator/`, `audit-forwarding/`, `logging-console/` |

After the profile stages below, create the Dev Spaces instance and configure the client:
[`clients/cline/`](../clients/cline/README.md) ("Dev Spaces instance", then the Cline settings).

## Profile stages

### H200 only

| Step | Stage and directory | GPUs |
|---|---|---|
| 12 | [`04-models`](../manifests/04-models/README.md): `h200/` | 2x H200 |
| 12a | optional: `04-models/inkling-2-mini/`, `04-models/nemotron-3-5-super-vl/` | 1x H200 each |
| 13 | [`05-subscriptions`](../manifests/05-subscriptions/README.md): `h200/` (or `h200-inkling-2-mini/`, `h200-nemotron-3-5-super-vl/`; for both optional models, an overlay of `h200/` with both components) | none |
| 14 | [`07-llmd-scaling`](../manifests/07-llmd-scaling/README.md): `h200/intelligent/`, `h200/random/` for the baseline | 3x H200 while it runs |
| 15 | [`08-evalhub`](../manifests/08-evalhub/README.md): `namespace/`, `evalhub/`, `MODEL=gemma-4-31b`; tokenizer through S3 or `tokenizer-h200/` | none |
| 16 | optional, [`09-guardrails`](../manifests/09-guardrails/README.md) path (c): `guarded-model/h200`, `maas-access/h200`, `topic-moderation/h200` | none |

### Single node with 4x L40S

| Step | Stage and directory | GPUs |
|---|---|---|
| 12 | `04-models`: `l40s/gemma-4-31b/` (or `l40s/gpt-oss-120b/`; not both) | 4x L40S |
| 13 | `05-subscriptions`: `l40s/` | none |
| 14 | `07-llmd-scaling`: `l40s/intelligent/`, `l40s/random/` for the baseline | 4x L40S (same pods) |
| 15 | `08-evalhub`: `namespace/`, `evalhub/`, `MODEL=gemma-4-31b-l40s`; tokenizer through S3 or `tokenizer/` | none |
| 16 | optional, `09-guardrails` path (a): `guarded-model/l40s`, `maas-access/l40s`, `topic-moderation/l40s` | none |
| 16 | or path (b), topic plus harm moderation: `granite-model/l40s`, `guarded-model/l40s-harm`, `maas-access/l40s-harm`, `topic-moderation/l40s`, `harm-moderation/l40s` | one more L40S (a fifth GPU, or scale Gemma down) |

`05-subscriptions/l40s/` grants access to `gemma-4-31b-l40s` only. If you deploy
`l40s/gpt-oss-120b/` instead, write an overlay that copies `05-subscriptions/l40s/` and changes
the model name in its first replace operation (see the comment in its `kustomization.yaml`).

### Mixed H200 and L40S

| Step | Stage and directory | GPUs |
|---|---|---|
| 12 | `04-models`: `h200-l40s/` | 1x H200 and 2x L40S |
| 13 | `05-subscriptions`: `h200-l40s/` | none |
| 14 | `07-llmd-scaling`: no directory | |
| 15 | `08-evalhub`: as in the other profiles, with `MODEL` set to the model you benchmark | none |
| 16 | `09-guardrails`: no directory | |

Gaps in the mixed profile:

- Stage 07 overlays include `04-models/h200/` or `04-models/l40s/gemma-4-31b/`, which define
  the same model names as `h200-l40s/` with other replica counts. To compare schedulers, write an
  overlay of `04-models/h200-l40s/` that adds the ConfigMap from
  `07-llmd-scaling/<gpu>/scheduler-configs/` and the same `scheduler.config` patch as
  `07-llmd-scaling/<gpu>/intelligent/`.
- Stage 09 has no `maas-access` directory for `05-subscriptions/h200-l40s/`. Write an overlay of
  `09-guardrails/maas-access/h200/` with the same changes as `05-subscriptions/h200-l40s/`.

## Directories that replace each other

Several directories create objects with the same names. Applying one replaces the other.

| If you use | Then | Because |
|---|---|---|
| A stage 07 overlay | apply the stage 07 overlay instead of the stage 04 directory it includes | Applying the stage 04 directory again removes the scheduler configuration reference. KServe keeps the last configuration; apply `07-llmd-scaling/<gpu>/intelligent/` to return to the default |
| `07-llmd-scaling/h200/*` | expect `gemma-4-31b` at 2 replicas | The overlay raises the replicas for the comparison; apply `04-models/h200/` to return to 1 (and lose the scheduler reference, see above) |
| A `09-guardrails/maas-access/*` directory | apply it instead of the stage 05 directory | It includes the stage 05 access policy and subscriptions and adds the guarded models. Applying stage 05 again removes the guarded models |
| `04-models/h200/` and `04-models/h200-l40s/` | apply only one | Both define `gemma-4-31b` |
| `04-models/l40s/gemma-4-31b/` and `04-models/h200-l40s/` | apply only one | Both define `gemma-4-31b-l40s` (2 replicas against 1) |
| Any two stage 05 directories | apply exactly one | All of them create the same four objects |

With GitOps, give each set of objects exactly one Application, and change its path when you move
to a stage 07 overlay or a `maas-access` directory. See [`gitops.md`](gitops.md).
