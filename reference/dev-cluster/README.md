# Development cluster configuration (reference)

Configuration exported from the development cluster that the stages in `manifests/` are built
and tested on. It shows what a working installation looks like. It is **not** a set of stage
manifests: do not apply it as is.

Exported on 9 December 2026 with [`hack/export-dev-cluster.sh`](../../hack/export-dev-cluster.sh)
(read-only `oc get`). Run the script again to refresh the files, then review the diff.

## Development cluster

| Item | Value |
| --- | --- |
| Platform | OpenShift 4.22.24 on AWS, connected (not air-gapped) |
| GPU node | 1 node with 4x NVIDIA L40S (46 GB, PCIe), tainted `nvidia.com/gpu:NoSchedule` |
| Domains | replaced with `example.com` and `apps.example.com` in the exported files |

Differences from the target environment: the cluster is connected (no mirror, no
ImageDigestMirrorSet), has no H200 GPUs and no Active Directory, and runs Dev Spaces on x86_64.

## Content

| Path | Objects |
| --- | --- |
| `operators/` | Namespace, OperatorGroup and Subscription per operator |
| `gpu/` | NodeFeatureDiscovery instance, NVIDIA ClusterPolicy |
| `storage/` | OpenShift Data Foundation StorageCluster (Ceph RBD, CephFS, Multicloud Object Gateway for S3) |
| `devspaces/` | CheCluster |
| `identity/` | Red Hat build of Keycloak instance and realm, OAuth identity provider (stand-in for LDAP) |
| `rhoai/` | DSCInitialization, DataScienceCluster |
| `maas/operator-created.yaml` | Objects the OpenShift AI operator created, for comparison: MaaS Config, MaasTenantConfig, AITenant, the default data science Gateway |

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
- **The MachineSet that sets the GPU taint,** because it holds AWS-specific IDs.

## Observations for the stages

- **Pinned operators.** OpenShift AI (`stable-3.5`, `rhods-operator.3.5.2`) and Connectivity Link
  (`stable-1.4`, `rhcl-operator.v1.4.4`) use `installPlanApproval: Manual` with `startingCSV`.
  Stage 00 should do the same, so that versions match the mirrored catalog.
- **Enabling MaaS.** In OpenShift AI 3.5.2, MaaS is enabled with
  `spec.components.aigateway.modelsAsAService.managementState: Managed`. The older field
  `kserve.modelsAsService` stays `Removed`.
- **The Gateway comes first.** With MaaS enabled, the operator creates the MaaS `Config`, a
  `MaasTenantConfig` in `models-as-a-service` and an `AITenant` in `ai-tenants`. All of them
  reference the Gateway `openshift-ingress/maas-default-gateway`, which the administrator must
  create. Until it exists, `ModelsAsAServiceReady` is `False` with "gateway
  openshift-ingress/maas-default-gateway not found". Observed on the development cluster.
- **The default Gateway is not for models.** The `data-science-gateway` created by the operator
  only admits routes from `openshift-ingress` and `redhat-ods-applications`. Models use
  `maas-default-gateway`.
- **MaaS usage logging.** It is off by default (`Config.spec.usageLogging: false`).
- **Leader Worker Set.** The operator is installed but has no `LeaderWorkerSetOperator` instance,
  so the LeaderWorkerSet API is not available. Only multi-node deployments need it.
- **Identity on the development cluster.** It uses Keycloak over OpenID Connect instead of
  LDAP. The realm allows any redirect URI and direct access grants, which is acceptable only for
  a development cluster. The Keycloak groups are not synchronised to OpenShift groups.
- **User workload monitoring.** It is not enabled yet: there is no `cluster-monitoring-config`
  ConfigMap.
