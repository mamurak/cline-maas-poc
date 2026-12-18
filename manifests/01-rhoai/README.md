# Stage 01: OpenShift AI

Configures OpenShift AI 3.5 for MaaS: the DSCInitialization with the OpenShift AI monitoring
stack, a DataScienceCluster with only the components this repository uses, the dashboard MaaS
pages and user workload monitoring.

Status: drafted, server dry run on the development cluster. The development cluster runs the
same DSCInitialization; its DataScienceCluster has three more components Managed (see
`NOTES.md`).

## Directories

| Directory | Content | When |
| --- | --- | --- |
| `user-workload-monitoring/` | ConfigMap `cluster-monitoring-config` with `enableUserWorkload: true` | only if the ConfigMap does not exist; otherwise merge (Apply, step 1) |
| `dsci/` | DSCInitialization `default-dsci`: applications namespace, monitoring with metrics, trusted CA bundle | always |
| `tracing/` | Optional: `dsci/` plus traces (Tempo) and the trace writer RBAC workaround | instead of `dsci/`, only for tracing |
| `datasciencecluster/` | DataScienceCluster `default-dsc`: KServe, MaaS (`aigateway`), dashboard, TrustyAI; others `Removed` | after stage 03 steps 1 to 6 |
| `dashboard/` | `OdhDashboardConfig` with `modelAsService: true` | after the DataScienceCluster |

The order across stages, because MaaS needs the Gateway, Connectivity Link and the database
before it is enabled:

| Step | What |
| --- | --- |
| 1 | Stage 00: operators and GPU instances |
| 2 | Stage 01: user workload monitoring, `dsci/` (or `tracing/`) |
| 3 | Stage 03: Gateway, Connectivity Link with the post-Ready steps, MaaS database and Secrets |
| 4 | Stage 01: `datasciencecluster/`, then `dashboard/` |
| 5 | Stage 03: checks and MaaS telemetry |
| 6 | Stage 02: identity; stage 06: LokiStack and usage logging; then stages 04 and 05 |

## Prerequisites

- Stage 00: the CSVs of OpenShift AI, Cluster Observability Operator, OpenTelemetry (and Tempo
  for `tracing/`) are `Succeeded`.
- A default storage class for the Prometheus volume of the monitoring stack (and the Tempo volume
  with `tracing/`).

## Placeholders

| Placeholder | File | Meaning |
| --- | --- | --- |
| `customCABundle: ""` | `dsci/dscinitialization.yaml` | Optional PEM bundle of extra CAs for OpenShift AI components (for example an internal S3 CA) |
| `size: 5Gi`, `retention: 90d` | `dsci/dscinitialization.yaml` | Prometheus volume size and retention of the OpenShift AI monitoring stack (operator defaults) |

## Apply

Manual:

1. User workload monitoring. Check whether the ConfigMap exists:

   ```bash
   oc get configmap cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}'
   ```

   - `NotFound`: apply the directory.

     ```bash
     oc apply -k manifests/01-rhoai/user-workload-monitoring
     ```

   - The ConfigMap exists: applying the directory would **replace** the whole configuration.
     Merge instead: add the top-level line `enableUserWorkload: true` (or change it to `true`)
     and write it back.

     ```bash
     oc get configmap cluster-monitoring-config -n openshift-monitoring \
       -o jsonpath='{.data.config\.yaml}' > cluster-monitoring-config.yaml
     vi cluster-monitoring-config.yaml        # add or set: enableUserWorkload: true
     oc set data configmap/cluster-monitoring-config -n openshift-monitoring \
       --from-file=config.yaml=cluster-monitoring-config.yaml
     ```

2. DSCInitialization (or `tracing/` instead, after the Tempo operator):

   ```bash
   oc apply -k manifests/01-rhoai/dsci
   ```

3. Continue with stage 03 steps 1 to 6 (Gateway, Connectivity Link, database).

4. DataScienceCluster, then the dashboard configuration:

   ```bash
   oc apply -k manifests/01-rhoai/datasciencecluster
   oc wait datasciencecluster default-dsc --for=condition=Ready --timeout=15m
   oc apply -k manifests/01-rhoai/dashboard
   ```

5. Continue with the stage 03 checks and the MaaS telemetry step.

GitOps (Argo CD):

- `user-workload-monitoring/` only if the cluster has no `cluster-monitoring-config` yet, or if
  Argo CD already owns that ConfigMap. Otherwise keep the manual merge.
- Application `01-dsci`: path `dsci/` (or `tracing/`).
- Application `01-dsc`: paths `datasciencecluster/` and `dashboard/`, synced after the stage 03
  Applications and manual steps. `dashboard/` needs the sync option
  `SkipDryRunOnMissingResource=true` in the same Application, or a later sync wave, because the
  dashboard creates `odh-dashboard-config` only after the DataScienceCluster reconciles.
- The DSCInitialization, DataScienceCluster and dashboard configuration carry
  `argocd.argoproj.io/sync-options: Delete=false`, so deleting an Application does not remove
  OpenShift AI.

## Verify

```bash
oc get dsci default-dsci -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
oc get dsc default-dsc -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
oc get odhdashboardconfig odh-dashboard-config -n redhat-ods-applications \
  -o jsonpath='{.spec.dashboardConfig.modelAsService}{"\n"}'
oc get pods -n openshift-user-workload-monitoring
oc get monitoringstack,thanosquerier,opentelemetrycollector -n redhat-ods-monitoring
```

Expected:

- DSCInitialization: `Ready=True`, `MonitoringReady=True`, `MonitoringStackAvailable=True`,
  `OpenTelemetryCollectorAvailable=True`, `ThanosQuerierAvailable=True`, `PersesAvailable=True`
  (`TempoAvailable=True` with `tracing/`). `AlertingAvailable=False` (`AlertingNotConfigured`)
  is expected.
- DataScienceCluster: `Ready=True`, `KserveReady`, `DashboardReady`, `TrustyAIReady`,
  `AIGatewayReady` and `ModelsAsAServiceReady` `True`; the removed components `False` with
  reason `Removed`.
- `modelAsService` is `true`; `prometheus-user-workload-*` pods run.

## Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| `MonitoringReady=False`, message "operator missing" | Cluster Observability Operator or OpenTelemetry (or Tempo for traces) not installed | Install them (stage 00) |
| `ModelsAsAServiceReady=False`, "gateway openshift-ingress/maas-default-gateway not found" | DataScienceCluster applied before the Gateway | Apply stage 03 `gateway/`; the controller recovers without further action |
| `ModelsAsAServiceReady=False`, "database Secret 'maas-db-config' not found in namespace 'redhat-ai-gateway-infra'" | Database Secret missing | Create it from the stage 03 template |
| The DataScienceCluster rejects `kserve.modelsAsService: Managed` | Deprecated field; it cannot be set back to `Managed` once `Removed` | Use `aigateway.modelsAsAService` |
| `oc apply -k dashboard` fails with NotFound | Dashboard component not reconciled yet | Wait for `DashboardReady=True` and apply again |
| Trace exports fail with `PermissionDenied: forbidden` in the collector log | Trace writer RBAC missing | Apply `tracing/` (contains `traces-writer-rbac.yaml`) |
| Other cluster monitoring settings disappeared | `user-workload-monitoring/` applied over an existing ConfigMap | Restore the previous `config.yaml` and merge as in step 1 |

Design notes, component choices and observations: [`NOTES.md`](NOTES.md).
