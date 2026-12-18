# Stage 00: notes

Design reasoning, sources and development cluster observations for [the stage README](README.md).

## Why pinned with manual approval

`installPlanApproval: Manual` with `startingCSV` installs exactly the tested version and stops
before every upgrade. On an air-gapped cluster the mirrored catalog decides which versions
exist; the pin makes a mismatch visible at install time (no InstallPlan) instead of installing
whatever is newest. The development cluster used this for OpenShift AI, Connectivity Link,
OpenTelemetry, Loki and Tempo; the other operators there were installed with `Automatic`
approval and have since been upgraded by OLM.

Where the versions come from:

- From `reference/dev-cluster/operators/` (exported on 9 and 10 December 2026): OpenShift AI
  `rhods-operator.3.5.2` (`stable-3.5`), Connectivity Link `rhcl-operator.v1.4.4`
  (`stable-1.4`), Cluster Observability Operator `v1.5.6`, OpenTelemetry
  `v0.158.0-202611240509`, Loki `v6.6.3` (`stable-6.6`), Tempo `v0.22.0-6`, GPU Operator
  `v26.7.3` (`v26.7`), Leader Worker Set `v1.0.1` (`stable-v1.0`), Dev Spaces `v3.31.5`.
- From the installed CSVs on the development cluster (18 December 2026), because the export has
  no `startingCSV` or an older one that OLM has since replaced automatically: cert-manager
  `cert-manager-operator.v1.21.0` and NFD `nfd.4.22.0-202612081239` (the export shows
  `nfd.4.22.0-202611210521`).
- MetalLB `metallb-operator.v4.22.0-202612090832` is the current CSV of the `stable` channel in
  the OpenShift 4.22 catalog on 18 December 2026; MetalLB is not installed on the development
  cluster.

Package names, channels and CSVs were confirmed with
`oc get packagemanifests -n openshift-marketplace` on the development cluster (connected,
default catalogs) on 18 December 2026. Every pinned CSV is an entry of its channel there. Newer
CSVs exist in the same channels (for example `rhods-operator.3.5.6`, `rhcl-operator.v1.4.6`);
they are not tested with this repository.

## Catalog source as a Component

The catalog source name of a mirror differs per environment (oc-mirror v2 names it after the
catalog image: `cs-redhat-operator-index-v4-22` and `cs-certified-operator-index-v4-22`). A Kustomize Component with two
JSON patches sets it once for every Subscription: the first patch sets the Red Hat catalog on
all Subscriptions, the second sets the certified catalog on `gpu-operator-certified` only. Each
operator directory includes the Component, so single directories and `required/` render the
same. `06-usage-logging/logging-operator/` includes it too.

## Operator by operator

- **Node Feature Discovery and NVIDIA GPU Operator:** the GPU Operator schedules its operands on
  nodes that NFD labels with the NVIDIA PCI vendor ID. The NFD instance keeps only the active
  lines of the operator's sample configuration. The ClusterPolicy is the operator default that
  runs on the development cluster (one node with 4x L40S); H200 nodes use the same policy. To
  test on the target: driver build with the Driver Toolkit on the target kernel (expected:
  ClusterPolicy `ready`, `nvidia-smi` in the driver pod lists the GPUs).
- **cert-manager:** the OpenShift AI GitOps chart (`red-hat-data-services/odh-gitops`, branch
  `rhoai-3.5`, commit `679eaa99`, `charts/rhai-on-openshift-chart/values.yaml`) lists
  cert-manager as a dependency of KServe and of Leader Worker Set, and Connectivity Link as a
  dependency of KServe.
- **Leader Worker Set:** the same chart marks it as needed for KServe only with wide expert
  parallelism ("Only required when run with WideEP"). The development cluster has the operator
  without a `LeaderWorkerSetOperator` instance, so the LeaderWorkerSet API is not served, and all
  models in stage 04 run. If you deploy multi-node models later, create the instance
  (`LeaderWorkerSetOperator` `cluster` in `openshift-lws-operator`, `managementState: Managed`).
  On the development cluster the DataScienceCluster condition
  `KserveLLMInferenceServiceWideEPDependencies` is `True` with the operator installed and no
  instance.
- **Connectivity Link:** installed into `openshift-operators` (global OperatorGroup), as on the
  development cluster. OLM creates the dependency Subscriptions for Authorino, Limitador and
  DNS operators itself, with automatic approval; they are not exported or listed here.
- **Cluster Observability Operator and OpenTelemetry:** the OpenShift AI monitoring controller
  stops with "operator missing" if metrics or traces are set in the DSCInitialization without
  them. Source: `red-hat-data-services/rhods-operator`, branch `rhoai-3.5` (commit `b22a3884`;
  OpenShift AI 3.5.2 is tag `rhoai-3.5.2`),
  `internal/controller/services/monitoring/monitoring_controller_support.go`
  (`checkMonitoringPreconditions`: OpenTelemetry for metrics or traces, Cluster Observability
  Operator for metrics, Tempo for traces).
- **Loki:** `stable-6.6`. The OpenShift 4.22 catalog also has `stable-6.7` (default channel);
  the LokiStack `usage` was only tested with 6.6.
- **Tempo:** only for traces. Optional.
- **OpenShift AI:** `stable-3.5`. The catalog's default channel `stable-3.x` would move to 3.6.
  The operator creates the DSCInitialization `default-dsci` on startup.
- **Dev Spaces:** the client IDE. The instance (CheCluster, with the Open VSX choice for
  air-gapped clusters) is in [`clients/cline/devspaces/checluster/`](../../clients/cline/devspaces/checluster/).
- **MetalLB:** only for the `gateway/metallb` variant of stage 03.

Left out on purpose:

- **OpenShift Data Foundation:** storage on the development cluster only. The target uses its
  own block storage and S3.
- **Red Hat build of Keycloak:** identity provider of the development cluster only. The target
  uses LDAP (stage 02).
- **OpenShift GitOps:** optional; install it if you use the GitOps path. Not needed for the
  manual path.
- **OpenShift Logging:** only for audit forwarding, kept in `06-usage-logging/logging-operator/`.

## Service Mesh

OpenShift 4.22 implements Gateway API with OpenShift Service Mesh 3: when the GatewayClass
`openshift-default` is created (stage 03), the ingress operator installs istiod in
`openshift-ingress`. It does not need a Subscription, but the `servicemeshoperator3` package and
its images must be in the mirror. On the development cluster the GatewayClass reports
`ControllerInstalled=True` ("istiod v1.28.10 installed") and no Service Mesh Subscription or CSV
exists. Service Mesh 2 must not be installed: the stage 03 prerequisites list it. To test on an
air-gapped cluster whose mirrored catalog has a different name: `ControllerInstalled=True` on
the GatewayClass.

## GitOps

The odh-gitops chart can also install operators (OLM Subscriptions with one global
`installPlanApproval`). This repository keeps explicit Subscriptions, because each needs its own
pinned CSV and the chart version on the `rhoai-3.5` branch (`Chart.yaml` version `3.4.0` at
commit `679eaa99`) could not be matched to the published chart v3.5. See the stage 01 notes.

Argo CD cannot approve InstallPlans. Teams that want this automated use a Job or an Argo CD
resource hook that approves only plans containing the pinned CSV. Not part of this repository.
