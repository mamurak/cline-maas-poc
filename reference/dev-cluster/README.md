# Development cluster configuration (reference)

Configuration exported from the development cluster that the stages in `manifests/` are built
and tested on. It shows what a working installation looks like. It is **not** a set of stage
manifests: do not apply it as is. The stages under `manifests/` are the applicable form; the
mapping below says which stage covers each file.

Exported on 9 December 2026 (MaaS platform objects added on 10 December) with
[`hack/export-dev-cluster.sh`](../../hack/export-dev-cluster.sh) (read-only `oc get`). Run the
script again to refresh the files, then review the diff.

## Development cluster

| Item | Value |
| --- | --- |
| Platform | OpenShift 4.22.24 on AWS, connected: default catalogs, no mirror, no ImageDigestMirrorSet |
| GPU node | 1 node with 4x NVIDIA L40S (46 GB, PCIe), tainted `nvidia.com/gpu:NoSchedule` |
| Identity | No directory: Keycloak and htpasswd identity providers, groups created by hand |
| Storage | OpenShift Data Foundation (block, file, S3 through the Multicloud Object Gateway) and the AWS EBS storage classes |
| Domains | replaced with `example.com` and `apps.example.com` in the exported files |

The stages assume x86_64 nodes.

## Inventory and mapping

| File | Objects | Covered by | Notes |
| --- | --- | --- | --- |
| `operators/nfd.yaml` | Namespace, OperatorGroup, Subscription | `manifests/00-operators/nfd/` | Stage pins the installed CSV |
| `operators/gpu-operator.yaml` | same | `manifests/00-operators/gpu-operator/` | |
| `operators/cert-manager.yaml` | same | `manifests/00-operators/cert-manager/` | Stage adds `startingCSV` |
| `operators/leader-worker-set.yaml` | same | `manifests/00-operators/leader-worker-set/` | |
| `operators/rhcl-operator.yaml` | Subscription | `manifests/00-operators/connectivity-link/` | |
| `operators/cluster-observability-operator.yaml` | Namespace, OperatorGroup, Subscription | `manifests/00-operators/cluster-observability/` | |
| `operators/opentelemetry.yaml` | same | `manifests/00-operators/opentelemetry/` | |
| `operators/loki.yaml` | same | `manifests/00-operators/loki/` | |
| `operators/tempo.yaml` | same | `manifests/00-operators/tempo/` (optional) | |
| `operators/redhat-ods-operator.yaml` | same | `manifests/00-operators/openshift-ai/` | |
| `operators/devspaces.yaml` | Subscription | `manifests/00-operators/devspaces/` | |
| `operators/gitops.yaml` | Namespace, OperatorGroup, Subscription | not covered | Optional, for the GitOps path |
| `operators/odf.yaml` | same | dev-only | Storage of the development cluster |
| `operators/rhbk.yaml` | same | dev-only | Keycloak of the development cluster |
| `gpu/nodefeaturediscovery.yaml`, `gpu/clusterpolicy.yaml` | NFD instance, ClusterPolicy | `manifests/00-operators/gpu-instances/` | NFD configuration reduced to its active lines |
| `rhoai/dscinitialization.yaml` | DSCInitialization | `manifests/01-rhoai/dsci/`, traces in `manifests/01-rhoai/tracing/` | |
| `rhoai/datasciencecluster.yaml` | DataScienceCluster | `manifests/01-rhoai/datasciencecluster/` | Stage sets `workbenches`, `mlflowoperator`, `ogx` to `Removed` |
| `rhoai/odh-dashboard-config.yaml` | OdhDashboardConfig | `manifests/01-rhoai/dashboard/` (`modelAsService` only) | |
| `rhoai/auth.yaml` | Auth | `manifests/02-identity/auth/` | |
| `monitoring/cluster-monitoring-config.yaml` | ConfigMap | `manifests/01-rhoai/user-workload-monitoring/` | |
| `monitoring/tracing.yaml` | ClusterRole, ClusterRoleBinding | `manifests/01-rhoai/tracing/` | Workaround |
| `monitoring/usage-logging.yaml` | ObjectBucketClaim, LokiStack | LokiStack: `manifests/06-usage-logging/lokistack/`; ObjectBucketClaim: dev-only | Stage uses an S3 Secret template instead of the claim |
| `maas/gateway.yaml` | GatewayClass, ConfigMap, Gateway | `manifests/03-gateway-maas/gateway/base/` | Live Gateway has an extra HTTP listener |
| `maas/kuadrant.yaml` | Namespace, Kuadrant, Authorino, annotated Service | `manifests/03-gateway-maas/connectivity-link/` | Authorino TLS and the Service annotation are manual post-Ready steps there |
| `maas/postgres.yaml` | PVC, Service, Deployment | `manifests/03-gateway-maas/maas-db/postgres-poc/` | Stage uses the PostgreSQL digest from the OpenShift AI operator and a storage class placeholder |
| `maas/operator-created.yaml` | MaaS Config, MaasTenantConfig, AITenant, default Gateway | `manifests/03-gateway-maas/maas-telemetry/`, `manifests/06-usage-logging/usage-logging/` (patches) | For comparison; created by the operator |
| `identity/oauth.yaml` | OAuth with Keycloak and htpasswd providers | dev-only; target: `manifests/02-identity/ldap/` | |
| `identity/keycloak.yaml` | Keycloak, KeycloakRealmImport | dev-only | The realm allows any redirect URI and direct access grants: development only. Keycloak groups are not synchronised to OpenShift groups |
| `identity/groups.yaml` | Groups by hand | dev-only; target: `manifests/02-identity/group-sync/` | |
| `storage/storagecluster.yaml` | OpenShift Data Foundation StorageCluster | dev-only | |
| `devspaces/checluster.yaml` | CheCluster | `clients/cline/devspaces/checluster/base/` | Same defaults; the dev instance runs in `openshift-operators`, the client directory uses `openshift-devspaces` |
| `benchmarks/evalhub-db-networkpolicy.yaml` | NetworkPolicy | dev-only | No longer used since Eval Hub switched to SQLite |
| `benchmarks/test-data-objectbucketclaim.yaml` | ObjectBucketClaim | dev-only | Stage 08 uses an S3 Secret template (`manifests/08-evalhub/test-data-s3/`) |

Which stage manifests are applied on this cluster, and how the live objects differ from them, is
listed in [`applied-manifests.md`](applied-manifests.md).

Dev-only, never part of the target design: htpasswd and Keycloak identity providers and the groups
created by hand, OpenShift Data Foundation and ObjectBucketClaims, and the benchmark helper files
under `benchmarks/`.

## How the files are cleaned

- `status`, server-generated metadata, and OLM, SCC and pod-security labels and annotations are
  removed.
- OperatorGroups get the namespace name instead of the generated name.
- Cluster domains become `example.com`, private IPv4 addresses become `192.0.2.10`, email
  domains become `example.com`.
- Passwords, client secrets and tokens become `CHANGE-ME-...`. Secrets are not exported.

Not exported:

- **Dependency subscriptions:** OLM creates these itself, for example Authorino, Limitador and
  DNS for Connectivity Link, the ODF component operators, and the DevWorkspace operator.
- **Default instances an operator creates on its own:** CertManager `cluster`, ArgoCD
  `openshift-gitops`, DevWorkspaceOperatorConfig.
- **Changes to operator-managed objects:** the `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE`
  variables on the `authorino` Deployment (see stage 03).
- **The MachineSet that sets the GPU taint,** because it holds AWS-specific IDs.

## Where the platform history went

The dated notes of how the platform was installed on this cluster moved into the stage notes,
next to the manifests they explain:

| Topic | Now in |
| --- | --- |
| Installing the MaaS platform (community guide, deviations, result) | [`manifests/03-gateway-maas/NOTES.md`](../../manifests/03-gateway-maas/NOTES.md) |
| MaaS monitoring (metrics, gateway telemetry) | [`manifests/01-rhoai/NOTES.md`](../../manifests/01-rhoai/NOTES.md#monitoring), [`manifests/03-gateway-maas/NOTES.md`](../../manifests/03-gateway-maas/NOTES.md#maas-telemetry) |
| MaaS usage logging | [`manifests/06-usage-logging/NOTES.md`](../../manifests/06-usage-logging/NOTES.md#lokistack-and-usage-logging) |
| Tracing | [`manifests/01-rhoai/NOTES.md`](../../manifests/01-rhoai/NOTES.md#tracing) |
| User access (htpasswd stand-in) | [`manifests/02-identity/NOTES.md`](../../manifests/02-identity/NOTES.md#observed-on-the-development-cluster) |
| Pinned operators, Leader Worker Set | [`manifests/00-operators/NOTES.md`](../../manifests/00-operators/NOTES.md) |

The headings below keep older links working.

### Installing the MaaS platform on the development cluster

See [`manifests/03-gateway-maas/NOTES.md`](../../manifests/03-gateway-maas/NOTES.md#observed-on-the-development-cluster).

### Enabling MaaS monitoring on the development cluster

See [`manifests/01-rhoai/NOTES.md`](../../manifests/01-rhoai/NOTES.md#monitoring) and
[`manifests/03-gateway-maas/NOTES.md`](../../manifests/03-gateway-maas/NOTES.md#maas-telemetry).

### Enabling MaaS usage logging on the development cluster

See [`manifests/06-usage-logging/NOTES.md`](../../manifests/06-usage-logging/NOTES.md#lokistack-and-usage-logging).

### Enabling tracing on the development cluster

See [`manifests/01-rhoai/NOTES.md`](../../manifests/01-rhoai/NOTES.md#tracing).

### Setting up user access on the development cluster

See [`manifests/02-identity/NOTES.md`](../../manifests/02-identity/NOTES.md#observed-on-the-development-cluster).
Stage 05 `l40s/` was applied unchanged; see
[the stage 05 notes](../../manifests/05-subscriptions/NOTES.md#observed-on-the-development-cluster).

## Deploying the Gemma model on the development cluster

On 10 December 2026 `manifests/04-models/l40s/gemma-4-31b` was applied unchanged; the results
are in [the stage 04 notes](../../manifests/04-models/NOTES.md#observed-on-the-development-cluster).
For the test, a temporary MaaS authorization policy and subscription for all authenticated users
were created by hand (not exported, not part of this repository). They were removed on
11 December 2026, after stage 05 was applied.

## Running the scaling benchmarks on the development cluster

On 16 December 2026, stages 07 and 08 were applied for the scaling use case:

1. **Eval Hub database:** role and database `evalhub` in the MaaS PostgreSQL
   (`redhat-ods-applications`, PostgreSQL 16, no TLS, so `sslmode=disable` in the Secret
   `evalhub-db`). The namespace has a NetworkPolicy that blocks other namespaces, and the Eval
   Hub server failed its readiness check with a database dial timeout until
   `benchmarks/evalhub-db-networkpolicy.yaml` was added.
2. **Stage 08** applied as described in its README: namespace, Eval Hub, tokenizer copy, the
   GuideLLM provider registered through the API, a MaaS API key of `maas-admin` (subscription
   `admins`) in the Secret `maas-api-key`.
3. **Stage 07:** the scheduler configuration was switched between `random` and `intelligent`
   with the overlays while no benchmark ran. `intelligent` is applied again.
4. **Benchmarks:** the plain GuideLLM Job and Eval Hub jobs, about 80 minutes of load in
   total.
5. **Simplified procedure, later the same day:** Eval Hub switched to SQLite (the `evalhub`
   database, its role and the NetworkPolicy stay in place but are unused), the tokenizer moved
   to an S3 bucket from `benchmarks/test-data-objectbucketclaim.yaml`, the provider was
   registered again, and two short jobs ran with thinking on. The report script
   `scripts/benchmarks/evalhub-report.py` produced the table in the stage 08 README. The results are in the READMEs of
   [stage 07](../../manifests/07-llmd-scaling/NOTES.md#results-on-the-development-cluster) and
   [stage 08](../../manifests/08-evalhub/NOTES.md#results-on-the-development-cluster).
