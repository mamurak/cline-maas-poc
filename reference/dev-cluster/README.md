# Development cluster configuration (reference)

Configuration exported from the development cluster that the stages in `manifests/` are built
and tested on. It shows what a working installation looks like. It is **not** a set of stage
manifests: do not apply it as is.

Exported on 9 December 2026 (MaaS platform objects added on 10 December) with [`hack/export-dev-cluster.sh`](../../hack/export-dev-cluster.sh)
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
| `rhoai/` | DSCInitialization, DataScienceCluster, dashboard configuration (`modelAsService: true`) |
| `monitoring/` | `cluster-monitoring-config` with user workload monitoring enabled |
| `maas/kuadrant.yaml` | Kuadrant instance, Authorino with the TLS listener, the annotated Authorino Service |
| `maas/gateway.yaml` | GatewayClass `openshift-default`, gateway proxy resource options, Gateway `maas-default-gateway` |
| `maas/postgres.yaml` | PostgreSQL 16 for the MaaS API key store (PVC, Service, Deployment; the Secrets are not exported) |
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

## Installing the MaaS platform on the development cluster

On 10 December 2026 the MaaS platform was installed by following Phases 2 to 4 of the community
guide [rhoai-maas-guide](https://github.com/rh-aiservices-bu/rhoai-maas-guide) (commit
`d2e6c3b`), with these deviations and observations:

- **Skipped:** Phase 1, because its Subscriptions use the unpinned channels `stable`
  (Connectivity Link) and `stable-3.x` (OpenShift AI). Also skipped: the guide's
  DataScienceCluster, which enables components outside this repository's scope, and its GPU
  HardwareProfile.
- **Authorino serving certificate.** The guide creates the Authorino Service with the
  `service.beta.openshift.io/serving-cert-secret-name` annotation before the Kuadrant
  instance. With Connectivity Link 1.4.4, the Authorino operator then took over the Service and
  removed the annotation, so `authorino-server-cert` was never created. Annotating the Service
  after Kuadrant was `Ready` worked, and the annotation persisted.
- **Authorino CA environment.** `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE` are set on the
  `authorino` Deployment with `oc set env`. That Deployment is operator-managed and not
  exported. The values persisted after the operator reconciled. To test: they survive an
  operator upgrade.
- **DNS.** On AWS, OpenShift created a DNSRecord for the Gateway listener hostname
  (`maas.apps.<domain>`) pointing at the cloud load balancer. Without a cloud load balancer,
  the Gateway needs MetalLB and a DNS record or passthrough Route instead.
- **Database secret in two namespaces.** In OpenShift AI 3.5, `maas-api` runs in
  `redhat-ai-gateway-infra` and reads `maas-db-config` there. Its connection URL must use the
  fully qualified Service name `postgres.redhat-ods-applications.svc`.
- **Route label.** The Gateway admits routes only from namespaces labelled
  `maas.opendatahub.io/gateway-access: "true"`. The operator sets the label on
  `redhat-ai-gateway-infra`, and `manifests/04-models` sets it on the model namespace.
- **Result.** `ModelsAsAServiceReady=True`. `/maas-api/health` returns
  `{"status":"healthy"}` over the ingress certificate, and `/v1/models` without an API key
  returns HTTP 401.

## Deploying the Gemma model on the development cluster

On 10 December 2026 `manifests/04-models/l40s/gemma-4-31b` was applied unchanged; the results
are in [the stage 04 README](../../manifests/04-models/README.md#observed-on-the-development-cluster).
For the test, a temporary MaaS authorization policy and subscription for all authenticated users
were created by hand (not exported, not part of this repository). Stage 05 replaces them with
subscriptions per group.

The MaaS API key cleanup CronJob in `redhat-ai-gateway-infra` failed its first run, which
started before `maas-api` was ready. The next scheduled run succeeded. No action is needed.
