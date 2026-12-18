# Stage 00: operators

Installs the operators the MaaS platform needs from the mirrored catalog, pinned to tested
versions with manual InstallPlan approval, and creates the GPU instances (Node Feature
Discovery, NVIDIA ClusterPolicy).

Status: drafted, server dry run on the development cluster. The versions are the ones running
there.

## Directories

| Directory | Content | Needed |
| --- | --- | --- |
| `catalog-source/` | Kustomize Component that sets `spec.source` of every Subscription | always (included by every operator directory) |
| `required/` | All required operators below in one apply | yes |
| `nfd/` | Node Feature Discovery (`nfd`, `stable`) | yes |
| `gpu-operator/` | NVIDIA GPU Operator (`gpu-operator-certified`, `v26.7`, certified catalog) | yes |
| `cert-manager/` | cert-manager Operator for Red Hat OpenShift (`openshift-cert-manager-operator`, `stable-v1`) | yes |
| `leader-worker-set/` | Leader Worker Set (`leader-worker-set`, `stable-v1.0`); no instance, see `NOTES.md` | yes |
| `connectivity-link/` | Red Hat Connectivity Link (`rhcl-operator`, `stable-1.4`) | yes |
| `cluster-observability/` | Cluster Observability Operator (`cluster-observability-operator`, `stable`) | yes |
| `opentelemetry/` | Red Hat build of OpenTelemetry (`opentelemetry-product`, `stable`) | yes |
| `loki/` | Loki Operator (`loki-operator`, `stable-6.6`) | yes |
| `openshift-ai/` | Red Hat OpenShift AI (`rhods-operator`, `stable-3.5`) | yes |
| `devspaces/` | Red Hat OpenShift Dev Spaces (`devspaces`, `stable`), the client IDE | for the Cline client |
| `tempo/` | Tempo Operator (`tempo-product`, `stable`) | only for tracing (`01-rhoai/tracing`) |
| `metallb/` | MetalLB Operator (`metallb-operator`, `stable`) | only for `03-gateway-maas/gateway/metallb` |
| `gpu-instances/` | NodeFeatureDiscovery `nfd-instance`, ClusterPolicy `gpu-cluster-policy` | yes, after the operators |

Pinned versions (`startingCSV`):

| Package | Namespace | CSV |
| --- | --- | --- |
| `nfd` | `openshift-nfd` | `nfd.4.22.0-202612081239` |
| `gpu-operator-certified` | `nvidia-gpu-operator` | `gpu-operator-certified.v26.7.3` |
| `openshift-cert-manager-operator` | `cert-manager-operator` | `cert-manager-operator.v1.21.0` |
| `leader-worker-set` | `openshift-lws-operator` | `leader-worker-set.v1.0.1` |
| `rhcl-operator` | `openshift-operators` | `rhcl-operator.v1.4.4` |
| `cluster-observability-operator` | `openshift-cluster-observability-operator` | `cluster-observability-operator.v1.5.6` |
| `opentelemetry-product` | `openshift-opentelemetry-operator` | `opentelemetry-operator.v0.158.0-202611240509` |
| `loki-operator` | `openshift-operators-redhat` | `loki-operator.v6.6.3` |
| `rhods-operator` | `redhat-ods-operator` | `rhods-operator.3.5.2` |
| `devspaces` | `openshift-operators` | `devspacesoperator.v3.31.5` |
| `tempo-product` | `openshift-tempo-operator` | `tempo-operator.v0.22.0-6` |
| `metallb-operator` | `metallb-system` | `metallb-operator.v4.22.0-202612090832` |

Not part of this stage: the Red Hat OpenShift Logging operator (only for audit forwarding, in
`06-usage-logging/logging-operator/`), and the operators that the development cluster uses for
its own fixtures (OpenShift Data Foundation, Red Hat build of Keycloak, OpenShift GitOps).

## Prerequisites

- OpenShift 4.22 with a mirrored catalog (oc-mirror v2) that contains every package and CSV in
  the table above, and the ImageDigestMirrorSet and ImageTagMirrorSet from oc-mirror applied.
- The OpenShift Service Mesh 3 package (`servicemeshoperator3`) in the mirrored catalog. Do not
  subscribe to it: the ingress operator installs Service Mesh 3 itself for Gateway API when the
  GatewayClass is created (stage 03). See `NOTES.md`.
- OpenShift Service Mesh 2 is not installed (`oc get csv -A | grep servicemeshoperator` shows no
  `servicemeshoperator.v2`).
- Cluster administrator rights.

## Placeholders

| Placeholder | File | Meaning |
| --- | --- | --- |
| `redhat-operators` | `catalog-source/kustomization.yaml` | Name of the mirrored catalog source with the Red Hat operators. oc-mirror v2 generates `cs-redhat-operator-index-v4-22`; keep the default only if you renamed the source |
| `certified-operators` | `catalog-source/kustomization.yaml` | Name of the mirrored catalog source with the certified operators (NVIDIA GPU Operator). oc-mirror v2 generates `cs-certified-operator-index-v4-22` |
| `startingCSV` values | `*/operator.yaml` | CSV versions; must exist in the mirrored catalog (see Verify). NFD and MetalLB follow the OpenShift z-stream |

## Apply

Manual:

1. Set the catalog source names in `catalog-source/kustomization.yaml`, then check that every
   pinned CSV is in the mirrored catalog:

   ```bash
   oc get catalogsource -n openshift-marketplace
   oc kustomize manifests/00-operators/required | grep -E 'name:|channel:|startingCSV:|source:'
   ```

2. Apply the required operators (and optionally `devspaces`, `tempo`, `metallb`):

   ```bash
   oc apply -k manifests/00-operators/required
   oc apply -k manifests/00-operators/devspaces        # client IDE
   oc apply -k manifests/00-operators/tempo            # only for tracing
   oc apply -k manifests/00-operators/metallb          # only for gateway/metallb
   ```

3. Approve the InstallPlans (manual step, also with GitOps). Each Subscription waits with
   `InstallPlanPending`. Approve only the InstallPlan that contains the pinned CSV:

   ```bash
   # Pending install plans and their CSVs
   oc get installplan -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,APPROVED:.spec.approved,CSV:.spec.clusterServiceVersionNames

   # Approve the plan of one pinned CSV: approve_csv <namespace> <csv>
   approve_csv() {
     ip=$(oc get installplan -n "$1" -o jsonpath='{range .items[?(@.spec.approved==false)]}{.metadata.name}{" "}{.spec.clusterServiceVersionNames}{"\n"}{end}' | grep -F "$2" | awk '{print $1}' | head -1)
     if [ -n "$ip" ]; then oc patch installplan "$ip" -n "$1" --type merge -p '{"spec":{"approved":true}}'; else echo "no pending plan for $2 in $1"; fi
   }
   approve_csv openshift-nfd nfd.4.22.0-202612081239
   approve_csv nvidia-gpu-operator gpu-operator-certified.v26.7.3
   approve_csv cert-manager-operator cert-manager-operator.v1.21.0
   approve_csv openshift-lws-operator leader-worker-set.v1.0.1
   approve_csv openshift-operators rhcl-operator.v1.4.4
   approve_csv openshift-cluster-observability-operator cluster-observability-operator.v1.5.6
   approve_csv openshift-opentelemetry-operator opentelemetry-operator.v0.158.0-202611240509
   approve_csv openshift-operators-redhat loki-operator.v6.6.3
   approve_csv redhat-ods-operator rhods-operator.3.5.2
   approve_csv openshift-operators devspacesoperator.v3.31.5         # if applied
   approve_csv openshift-tempo-operator tempo-operator.v0.22.0-6     # if applied
   approve_csv metallb-system metallb-operator.v4.22.0-202612090832  # if applied
   ```

   In `openshift-operators`, OLM can put Connectivity Link, its dependencies (Authorino,
   Limitador, DNS) and Dev Spaces into one InstallPlan; approving it installs all of them.
   After the first install, OLM creates the next InstallPlan for the newest CSV in the channel
   and leaves it unapproved. Do not approve it unless you want that upgrade.

4. When every CSV is `Succeeded` (see Verify), apply the GPU instances:

   ```bash
   oc apply -k manifests/00-operators/gpu-instances
   ```

5. Only with `metallb/`: create the MetalLB instance (`oc apply -f -` with
   `apiVersion: metallb.io/v1beta1`, `kind: MetalLB`, `metadata: {name: metallb, namespace: metallb-system}`),
   then continue with `03-gateway-maas/gateway/metallb`.

GitOps (Argo CD):

- Application `00-operators`: path `manifests/00-operators/required` (plus `devspaces`, `tempo`,
  `metallb` as needed). Argo CD creates the Subscriptions; the InstallPlan approval (step 3)
  stays manual. Argo CD shows the Application healthy before the CSVs are installed.
- Application `00-gpu-instances`: path `manifests/00-operators/gpu-instances`, synced after the
  CSVs are `Succeeded`. With one Application for both, set the sync option
  `SkipDryRunOnMissingResource=true` so that the sync does not fail on the missing CRDs.

## Verify

```bash
# Every pinned CSV exists in the mirrored catalog (run before step 2)
oc get packagemanifest -n openshift-marketplace rhods-operator \
  -o jsonpath='{range .status.channels[?(@.name=="stable-3.5")].entries[*]}{.name}{"\n"}{end}'
# Subscriptions, installed CSVs and pending upgrades
oc get subscriptions.operators.coreos.com -A \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,CHANNEL:.spec.channel,INSTALLED:.status.installedCSV,STATE:.status.state
oc get csv -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,PHASE:.status.phase | sort -u -k2,2
# GPU instances
oc get nodefeaturediscovery -n openshift-nfd
oc get clusterpolicy gpu-cluster-policy -o jsonpath='{.status.state}{"\n"}'
oc get nodes -L nvidia.com/gpu.product -L nvidia.com/gpu.count
```

Expected:

- Each Subscription shows the pinned CSV as installed, `STATE` `UpgradePending` (a newer CSV
  waits for approval) or `AtLatestKnown`. Every CSV is `Succeeded`, including the dependencies
  `authorino-operator`, `limitador-operator`, `dns-operator` (and `devworkspace-operator` with
  Dev Spaces).
- The ClusterPolicy state is `ready`. GPU nodes carry `nvidia.com/gpu.product` (for example
  `NVIDIA-L40S` or `NVIDIA-H200`) and a GPU count.

## Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| Subscription condition `ResolutionFailed`, "no operators found in channel" | Catalog source name or channel not in the mirror | Fix `catalog-source/kustomization.yaml`; check the package with `oc get packagemanifest -n openshift-marketplace <package>` |
| No InstallPlan, Subscription stays without `installedCSV` | `startingCSV` not in the channel of the mirrored catalog | Pick a CSV from the channel entries (see Verify) and update `startingCSV` |
| `approve_csv` finds no plan in `openshift-operators` | The plan holds several CSVs and was approved already, or OLM merged it with another Subscription | List the plans of the namespace and approve the one that contains the CSV |
| An unexpected CSV is installed | An InstallPlan for the newest CSV was approved | Uninstall is disruptive; keep the version or follow the operator's documented downgrade path |
| ClusterPolicy stays `notReady`, driver pods in `ImagePullBackOff` | Driver or Driver Toolkit image not in the mirror | Mirror the images of the GPU Operator CSV and the release payload; check the IDMS |
| GPU nodes have no `nvidia.com/gpu.product` label | NFD instance missing or its worker not on the GPU node (taint) | Check `oc get pods -n openshift-nfd -o wide`; add tolerations if the GPU nodes have extra taints |

Design notes, version sources and observations: [`NOTES.md`](NOTES.md).
