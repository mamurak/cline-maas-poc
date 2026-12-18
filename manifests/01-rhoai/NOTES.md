# Stage 01: notes

Design reasoning, sources and development cluster observations for [the stage README](README.md).

## Component states

| Component | State | Why | Development cluster |
| --- | --- | --- | --- |
| `aigateway` | Managed | MaaS lives here in OpenShift AI 3.5 | Managed |
| `aigateway.modelsAsAService` | Managed | Enables MaaS (API keys, subscriptions, telemetry) | Managed |
| `aigateway.batchGateway` | Removed | Batch inference is not used | not set (reported `Removed`) |
| `dashboard` | Managed | Users create and revoke MaaS API keys in the dashboard | Managed |
| `kserve` | Managed | LLMInferenceService with llm-d for all models | Managed |
| `kserve.modelsAsService` | Removed | Deprecated location of MaaS. A CEL rule blocks `Removed` to `Managed` | Removed |
| `kserve.nim`, `modelCache`, `wva` | Removed | Not used (NIM needs a connected catalog; no model cache; no variant autoscaler) | Removed |
| `trustyai` | Managed | Eval Hub (stage 08) and NeMo Guardrails (stage 09) | Managed |
| `workbenches` | Removed | Developers work in Dev Spaces, not in workbenches | Managed (community guide default) |
| `mlflowoperator` | Removed | No experiment tracking in scope | Managed (community guide default) |
| `ogx` | Removed | No Llama Stack (OGX) workloads | Managed (community guide default) |
| `llamastackoperator` | Removed | Deprecated in favour of `ogx` | Removed |
| `aipipelines`, `feastoperator`, `kueue`, `mcplifecycleoperator`, `modelregistry`, `ray`, `sparkoperator`, `trainer`, `trainingoperator` | Removed | Not in scope | Removed |

Fields of the development cluster that are left at their defaults here: `trustyai.mcpGuardrailsMode`
(`false`), `kserve.nim.airGapped`, `kueue` queue names, `modelregistry.registriesNamespace`,
`workbenches.workbenchNamespace`.

Sources: `red-hat-data-services/rhods-operator`, branch `rhoai-3.5` (commit `b22a3884`;
OpenShift AI 3.5.2 is tag `rhoai-3.5.2`), `api/datasciencecluster/v2/datasciencecluster_types.go`
(component list), `api/components/v1alpha1/aigateway_types.go` (`modelsAsAService`,
`batchGateway`), `api/components/v1alpha1/kserve_types.go` (deprecated `modelsAsService` and its
CEL rule).

To test: switching `workbenches`, `mlflowoperator` and `ogx` to `Removed` on a cluster where they
were `Managed` removes their workloads. Expected: the DataScienceCluster stays `Ready`, MaaS and
models are not affected.

## Enabling MaaS: order

In OpenShift AI 3.5.2, MaaS is enabled with
`spec.components.aigateway.modelsAsAService.managementState: Managed`. With MaaS enabled, the
operator creates the MaaS `Config default`, a `MaasTenantConfig` in `models-as-a-service` and an
`AITenant` in `ai-tenants`. All reference the Gateway `openshift-ingress/maas-default-gateway`,
which the administrator creates (stage 03).

The upstream MaaS installation order is: database Secret, Gateway, then enable MaaS in the
DataScienceCluster. Source: `red-hat-data-services/models-as-a-service`, branch `rhoai-3.5`
(commit `bc2f5786`), `docs/content/install/maas-setup.md`. That is why the README applies the
DataScienceCluster after stage 03. The controller checks the database Secret as a blocking
prerequisite and Authorino TLS as a warning
(`maas-controller/pkg/platform/tenantreconcile/prerequisites.go`).

On the development cluster the DataScienceCluster was applied before the Gateway existed.
`ModelsAsAServiceReady` was `False` with "gateway openshift-ingress/maas-default-gateway not
found" and turned `True` once the Gateway and the rest of stage 03 were in place, without further
action.

The operator also creates its own Gateway `data-science-gateway` (dashboard). It only admits
routes from `openshift-ingress` and `redhat-ods-applications`; models use
`maas-default-gateway`.

## Monitoring

Enabled on the development cluster on 10 December 2026:

1. The OpenTelemetry operator is required as soon as metrics or traces are set, in addition to the
   Cluster Observability Operator; Tempo only for traces. Source:
   `red-hat-data-services/rhods-operator`, tag `rhoai-3.5.2`,
   `internal/controller/services/monitoring/monitoring_controller_support.go`
   (`checkMonitoringPreconditions`).
2. DSCInitialization metrics (`replicas: 1`, `5Gi`, `90d`, the operator defaults): the operator
   creates a MonitoringStack, a ThanosQuerier, Perses with data sources and an OpenTelemetry
   collector in `redhat-ods-monitoring`. The collector scrapes every ServiceMonitor and PodMonitor
   labelled `monitoring.opendatahub.io/scrape: "true"`: Limitador, the MaaS gateway, `maas-api`,
   and the vLLM and scheduler pods of each model.
3. MaaS gateway telemetry is a separate step on the `MaasTenantConfig` (stage 03).

User workload monitoring (`enableUserWorkload: true`) is independent of this stack. It is needed
for the cluster Thanos Querier queries of stage 07 and `scripts/benchmarks/`.

## Tracing

Enabled on the development cluster on 10 December 2026:

1. Tempo operator (`00-operators/tempo`).
2. DSCInitialization traces: `sampleRatio: "0.1"`, `storage.backend: pv`, retention `2160h` (the
   operator defaults). The operator creates a TempoMonolithic with OpenShift multitenancy (tenant
   `redhat-ods-monitoring`) on a 10Gi volume, adds a traces pipeline from its OpenTelemetry
   collector to Tempo, and creates an `Instrumentation`.
3. Write access for the collector (workaround, `tracing/traces-writer-rbac.yaml`): the collector
   authenticates to the Tempo gateway with its ServiceAccount token, but OpenShift AI 3.5.2 does
   not grant that account write access to the tenant. Every export failed with
   `PermissionDenied: forbidden` until the ClusterRole and ClusterRoleBinding were added
   (`create` on `tempo.grafana.com`, resource `redhat-ods-monitoring`, name `traces`).
4. Tracing per model: KServe injects tracing into vLLM and the llm-d scheduler only when the
   LLMInferenceService has `spec.tracing`. Its default endpoint `http://otel-collector:4317` does
   not exist; the OpenShift AI collector Service is
   `data-science-collector-collector.redhat-ods-monitoring.svc.cluster.local:4317`. See the stage
   04 notes. Source: `red-hat-data-services/kserve`, branch `rhoai-3.5`,
   `pkg/apis/serving/v1alpha2/llm_inference_service_types.go` (`TracingSpec`) and
   `pkg/controller/v1alpha2/llmisvc/tracing.go`.

Result: Tempo received traces from the services `inference-scheduler` (root span
`gateway.request`) and `inference-server-decode` (vLLM).

Observations:

- The `Instrumentation` created by the operator points to `data-science-collector:4317`, a
  Service that does not exist. Workloads that rely on automatic instrumentation would not
  deliver traces. The model tracing above does not use it.
- Changing `spec.tracing` of a model rolls its pods. With all GPUs in use and two replicas, the
  rolling update stalls: `maxUnavailable` of 25% rounds down to 0, and the new pod waits for
  GPUs. On the development cluster the model was scaled to one replica, changed, and scaled back
  to two; one replica served throughout.

## Dashboard configuration

`modelAsService: true` was set on the development cluster with `oc patch` on 10 December 2026.
The development cluster also has `vLLMDeploymentOnMaaS: true`, which was switched on later in
the dashboard settings page (not by a manifest). It is not part of `dashboard/`; set it in the
dashboard if you want to deploy models on MaaS from the dashboard. To test: what the flag
changes in the deployment wizard. Expected: an option to publish a vLLM deployment on MaaS.

The dashboard component creates `odh-dashboard-config` with many more fields. `dashboard/` holds
only the field this repository needs; `oc apply` and Argo CD merge it into the live object.

## GitOps chart

The OpenShift AI GitOps chart (`oci://registry.redhat.io/rhai/rhai-on-openshift-chart`, source
`red-hat-data-services/odh-gitops`, branch `rhoai-3.5`, commit `679eaa99`,
`charts/rhai-on-openshift-chart/`) installs operators and renders DSCInitialization and
DataScienceCluster from values (`skipCrdCheck: true` for Argo CD). No example values file is
provided here, because:

- `Chart.yaml` on that branch says version `3.4.0`, so the values schema there could not be
  matched to the published chart v3.5;
- the chart has one `installPlanApproval` for all operators and no `startingCSV` per operator
  (only an optional `version` for some dependencies), while this repository pins every CSV;
- it would duplicate the explicit manifests of stages 00 and 01.

Useful facts from the chart values that this repository follows: KServe depends on cert-manager
and Connectivity Link, and needs Leader Worker Set only with wide expert parallelism; the chart's
Connectivity Link settings use an Authorino TLS listener with `certSecretRef`
`authorino-server-cert` (stage 03). To test before adopting the chart: render it with
`helm template` and compare with stages 00 and 01.
