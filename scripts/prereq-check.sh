#!/usr/bin/env bash
# Read-only prerequisite checks for MaaS with OpenShift AI 3.5 on OpenShift 4.22.
#
# For platform owners. Run it with the account you will apply the stages with (cluster-admin)
# or with a read-only account (then the permission checks report what is missing). It uses
# read-only oc commands only: get, auth can-i, whoami. It makes no HTTP requests of
# its own and changes nothing on the cluster. It never reads Secrets.
#
# Usage:
#   scripts/prereq-check.sh [--skip id,id] [--only id,id] [--list] [--no-color] [-h]
#
# Checks (ids for --skip and --only; see --list):
#   version      OpenShift 4.22
#   nodes        all nodes Ready
#   gpu          GPU nodes: nvidia.com/gpu.present, product label, allocatable GPUs, taint
#   operators    required operators installed and Succeeded (CSV name prefix), pinned versions
#   servicemesh2 Service Mesh 2 not installed
#   gatewayapi   Gateway API CRDs; catalog that the ingress operator uses for Service Mesh 3
#   uwm          user workload monitoring enabled
#   mirror       ImageDigestMirrorSet present and covering the source registries
#   catalogs     catalog sources READY; pinned package versions available
#   storage      default or named storage class
#   rhoai        DSCInitialization, DataScienceCluster, MaaS (informational)
#   devspaces    Dev Spaces and its CA bundle ConfigMaps (informational)
#   permissions  oc auth can-i for what the stages create
#
# Environment variables (all optional):
#   SKIP_CHECKS       comma-separated ids to skip (same as --skip)
#   ONLY_CHECKS       comma-separated ids to run (same as --only)
#   EXPECTED_OCP      expected OpenShift minor version (default 4.22)
#   GPU_PRODUCTS      accepted nvidia.com/gpu.product values (default NVIDIA-H200,NVIDIA-L40S)
#   AIRGAPPED         true (default): a missing ImageDigestMirrorSet is a FAIL; false: a WARN
#   CATALOG_SOURCE    catalog source for Red Hat packages, for example the oc-mirror generated
#                     cs-redhat-operator-index-v4-22 (default: any catalog that has the package)
#   CERTIFIED_CATALOG_SOURCE  same for the NVIDIA GPU Operator (default: any)
#   STORAGE_CLASS     storage class for the LokiStack and PostgreSQL (default: the default class)
#   MODEL_NAMESPACE   model namespace (default maas-models)
#   OC                oc binary (default oc)
#   REQUEST_TIMEOUT   per request (default 30s); RETRIES on timeouts (default 3)
#
# Before stage 00 the operators are not installed yet: run with --skip operators.
#
# Exit code: 0 no FAIL, 1 at least one FAIL, 2 cluster not reachable or bad usage.

set -uo pipefail

OC="${OC:-oc}"
REQUEST_TIMEOUT="${REQUEST_TIMEOUT:-30s}"
RETRIES="${RETRIES:-3}"
EXPECTED_OCP="${EXPECTED_OCP:-4.22}"
GPU_PRODUCTS="${GPU_PRODUCTS:-NVIDIA-H200,NVIDIA-L40S}"
AIRGAPPED="${AIRGAPPED:-true}"
CATALOG_SOURCE="${CATALOG_SOURCE:-}"
CERTIFIED_CATALOG_SOURCE="${CERTIFIED_CATALOG_SOURCE:-}"
STORAGE_CLASS="${STORAGE_CLASS:-}"
MODEL_NAMESPACE="${MODEL_NAMESPACE:-maas-models}"
SKIP_CHECKS="${SKIP_CHECKS:-}"
ONLY_CHECKS="${ONLY_CHECKS:-}"

ALL_CHECKS=(version nodes gpu operators servicemesh2 gatewayapi uwm mirror catalogs storage rhoai devspaces permissions)

declare -A DESCRIPTION=(
  [version]="OpenShift ${EXPECTED_OCP}"
  [nodes]="all nodes Ready"
  [gpu]="GPU nodes, labels, allocatable GPUs, taint"
  [operators]="required operators installed and Succeeded, pinned versions"
  [servicemesh2]="Service Mesh 2 not installed"
  [gatewayapi]="Gateway API CRDs, Service Mesh 3 catalog of the ingress operator"
  [uwm]="user workload monitoring enabled"
  [mirror]="ImageDigestMirrorSet present and covering the source registries"
  [catalogs]="catalog sources READY, pinned package versions available"
  [storage]="default or named storage class"
  [rhoai]="OpenShift AI and MaaS status (informational)"
  [devspaces]="Dev Spaces and CA bundle ConfigMaps (informational)"
  [permissions]="caller permissions for applying the stages"
)

# Operators: label|CSV name prefix|pinned version (empty: any)|required or optional|note
# Versions as pinned in stage 00 (manifests/00-operators/*/operator.yaml) and stage 06.
OPERATORS=(
  "OpenShift AI|rhods-operator.|3.5.2|required|"
  "Connectivity Link|rhcl-operator.|1.4.4|required|"
  "Authorino|authorino-operator.|1.4.4|required|dependency of Connectivity Link"
  "Limitador|limitador-operator.|1.4.3|required|dependency of Connectivity Link"
  "DNS operator|dns-operator.|1.4.3|required|dependency of Connectivity Link"
  "cert-manager|cert-manager-operator.|1.21.0|required|"
  "Leader Worker Set|leader-worker-set.|1.0.1|required|"
  "Node Feature Discovery|nfd.|4.22.0-202612081239|required|"
  "NVIDIA GPU Operator|gpu-operator-certified.|26.7.3|required|"
  "Cluster Observability|cluster-observability-operator.|1.5.6|required|"
  "OpenTelemetry|opentelemetry-operator.|0.158.0-202611240509|required|"
  "Loki|loki-operator.|6.6.3|required|"
  "Dev Spaces|devspacesoperator.|3.31.5|optional|client workspaces"
  "DevWorkspace|devworkspace-operator.|1.1.1|optional|dependency of Dev Spaces"
  "OpenShift Logging|cluster-logging.|6.6.3|optional|stage 06 audit forwarding"
  "Tempo|tempo-operator.|0.22.0-6|optional|tracing"
  "MetalLB|metallb-operator.|4.22.0-202612090832|optional|stage 03 metallb/ variant"
)

# Packages in the mirrored catalog: package|channel|version|red-hat or certified|required or optional
# Same pins as mirror/imageset-config.yaml.
PACKAGES=(
  "rhods-operator|stable-3.5|3.5.2|red-hat|required"
  "rhcl-operator|stable-1.4|1.4.4|red-hat|required"
  "authorino-operator|stable|1.4.4|red-hat|required"
  "limitador-operator|stable|1.4.3|red-hat|required"
  "dns-operator|stable|1.4.3|red-hat|required"
  "servicemeshoperator3|stable|3.3.8|red-hat|required"
  "openshift-cert-manager-operator|stable-v1|1.21.0|red-hat|required"
  "leader-worker-set|stable-v1.0|1.0.1|red-hat|required"
  "nfd|stable|4.22.0-202612081239|red-hat|required"
  "cluster-observability-operator|stable|1.5.6|red-hat|required"
  "opentelemetry-product|stable|0.158.0-202611240509|red-hat|required"
  "loki-operator|stable-6.6|6.6.3|red-hat|required"
  "devspaces|stable|3.31.5|red-hat|optional"
  "devworkspace-operator|fast|1.1.1|red-hat|optional"
  "cluster-logging|stable-6.6|6.6.3|red-hat|optional"
  "tempo-product|stable|0.22.0-6|red-hat|optional"
  "metallb-operator|stable|4.22.0-202612090832|red-hat|optional"
  "gpu-operator-certified|v26.7|26.7.3|certified|required"
)

# ---------------------------------------------------------------------------------------------
usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

COLOR=true
[[ -t 1 && -z "${NO_COLOR:-}" ]] || COLOR=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip) SKIP_CHECKS="${SKIP_CHECKS:+$SKIP_CHECKS,}${2:-}"; shift 2 ;;
    --skip=*) SKIP_CHECKS="${SKIP_CHECKS:+$SKIP_CHECKS,}${1#*=}"; shift ;;
    --only) ONLY_CHECKS="${2:-}"; shift 2 ;;
    --only=*) ONLY_CHECKS="${1#*=}"; shift ;;
    --no-color) COLOR=false; shift ;;
    --list)
      for c in "${ALL_CHECKS[@]}"; do printf '%-13s %s\n' "$c" "${DESCRIPTION[$c]}"; done
      exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1 (see --help)" >&2; exit 2 ;;
  esac
done

for id in ${SKIP_CHECKS//,/ } ${ONLY_CHECKS//,/ }; do
  [[ -n "${DESCRIPTION[$id]:-}" ]] || { echo "unknown check id: $id (see --list)" >&2; exit 2; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

N_PASS=0; N_WARN=0; N_FAIL=0; N_INFO=0
FINDINGS=()
CUR=""

if $COLOR; then
  C_PASS=$'\e[32m'; C_WARN=$'\e[33m'; C_FAIL=$'\e[31m'; C_INFO=$'\e[36m'; C_OFF=$'\e[0m'
else
  C_PASS=""; C_WARN=""; C_FAIL=""; C_INFO=""; C_OFF=""
fi

report() {  # level message
  local level="$1"; shift
  local color
  case "$level" in
    PASS) color="$C_PASS"; N_PASS=$((N_PASS + 1)) ;;
    WARN) color="$C_WARN"; N_WARN=$((N_WARN + 1)); FINDINGS+=("[WARN] $CUR: $*") ;;
    FAIL) color="$C_FAIL"; N_FAIL=$((N_FAIL + 1)); FINDINGS+=("[FAIL] $CUR: $*") ;;
    *)    color="$C_INFO"; N_INFO=$((N_INFO + 1)) ;;
  esac
  printf '%s[%s]%s %-12s %s\n' "$color" "$level" "$C_OFF" "$CUR" "$*"
}
pass() { report PASS "$@"; }
warn() { report WARN "$@"; }
fail() { report FAIL "$@"; }
info() { report INFO "$@"; }

# Read-only oc call with retries on transient API errors. Prints stdout; stderr of the last
# attempt goes to $WORK/err. Returns the exit code of oc.
ocq() {
  local attempt=1 rc
  while true; do
    "$OC" --request-timeout="$REQUEST_TIMEOUT" "$@" >"$WORK/out" 2>"$WORK/err"
    rc=$?
    if [[ $rc -eq 0 ]] || [[ $attempt -ge $RETRIES ]] || \
       ! grep -qiE 'timeout|timed out|connection refused|connection reset|unexpected EOF|TLS handshake|unable to connect|ServiceUnavailable|etcdserver|too many requests' "$WORK/err"; then
      cat "$WORK/out"
      return $rc
    fi
    attempt=$((attempt + 1))
    sleep 3
  done
}
last_err() { head -c 300 "$WORK/err" | tr '\n' ' '; }

should_run() {
  local id="$1"
  if [[ -n "$ONLY_CHECKS" ]] && [[ ",$ONLY_CHECKS," != *",$id,"* ]]; then return 1; fi
  if [[ ",$SKIP_CHECKS," == *",$id,"* ]]; then return 1; fi
  return 0
}

in_list() {  # value comma-list
  [[ ",$2," == *",$1,"* ]]
}

# ---------------------------------------------------------------------------------------------
check_version() {
  local v topo
  v="$(ocq get clusterversion version -o jsonpath='{.status.desired.version}')" || { fail "cannot read ClusterVersion: $(last_err)"; return; }
  if [[ "$v" == "$EXPECTED_OCP" || "$v" == "$EXPECTED_OCP".* ]]; then
    pass "OpenShift $v"
  else
    fail "OpenShift $v, expected $EXPECTED_OCP.x"
  fi
  local hist
  hist="$(ocq get clusterversion version -o jsonpath='{.status.history[0].state}')"
  [[ "$hist" == "Completed" ]] || warn "last update state is '$hist' (update in progress or failed)"
  topo="$(ocq get infrastructure cluster -o jsonpath='{.status.controlPlaneTopology}')"
  [[ "$topo" == "External" ]] && info "hosted control planes (controlPlaneTopology External)"
  [[ -n "$topo" && "$topo" != "External" ]] && info "control plane topology $topo"
}

check_nodes() {
  local lines notready=0 total=0 name ready
  lines="$(ocq get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}')" || { fail "cannot list nodes: $(last_err)"; return; }
  while IFS='|' read -r name ready; do
    [[ -z "$name" ]] && continue
    total=$((total + 1))
    if [[ "$ready" != "True" ]]; then notready=$((notready + 1)); warn "node $name is not Ready"; fi
  done <<<"$lines"
  [[ $notready -eq 0 ]] && pass "$total nodes, all Ready"
}

check_gpu() {
  local lines name product alloc taint driver
  lines="$(ocq get nodes -l nvidia.com/gpu.present=true -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.labels.nvidia\.com/gpu\.product}{"|"}{.status.allocatable.nvidia\.com/gpu}{"|"}{.spec.taints[?(@.key=="nvidia.com/gpu")].effect}{"|"}{.metadata.labels.nvidia\.com/cuda\.driver-version\.full}{"\n"}{end}')" \
    || { fail "cannot list nodes: $(last_err)"; return; }
  if [[ -z "${lines//[$'\n']/}" ]]; then
    fail "no node labelled nvidia.com/gpu.present=true (Node Feature Discovery and the NVIDIA GPU Operator ready?)"
    return
  fi
  declare -A per_product_nodes=() per_product_gpus=()
  while IFS='|' read -r name product alloc taint driver; do
    [[ -z "$name" ]] && continue
    if [[ -z "$product" ]]; then
      warn "node $name has no nvidia.com/gpu.product label (the stage 04 manifests select on it)"
      product="unknown"
    elif ! in_list "$product" "$GPU_PRODUCTS"; then
      warn "node $name: product $product is not in GPU_PRODUCTS ($GPU_PRODUCTS); adapt the nodeSelector in stage 04"
    fi
    if [[ -z "$alloc" || "$alloc" == "0" ]]; then
      fail "node $name: no allocatable nvidia.com/gpu (device plugin not ready?)"
      alloc=0
    fi
    if [[ "$taint" != *NoSchedule* ]]; then
      warn "node $name has no nvidia.com/gpu:NoSchedule taint (other workloads can use the GPU node; the manifests tolerate the taint)"
    fi
    [[ -n "$driver" ]] && info "node $name: $product, $alloc GPUs, driver $driver"
    per_product_nodes[$product]=$(( ${per_product_nodes[$product]:-0} + 1 ))
    per_product_gpus[$product]=$(( ${per_product_gpus[$product]:-0} + alloc ))
  done <<<"$lines"
  for product in "${!per_product_nodes[@]}"; do
    pass "$product: ${per_product_nodes[$product]} node(s), ${per_product_gpus[$product]} allocatable GPUs"
  done
  local state
  state="$(ocq get clusterpolicies.nvidia.com -o jsonpath='{range .items[*]}{.metadata.name}={.status.state}{" "}{end}' 2>/dev/null)"
  state="${state% }"
  if [[ -z "$state" ]]; then
    warn "no NVIDIA ClusterPolicy found"
  elif [[ "$state" == *"=ready"* ]]; then
    pass "ClusterPolicy $state"
  else
    warn "ClusterPolicy not ready: $state"
  fi
}

CSV_CACHE=""
load_csvs() {
  [[ -n "$CSV_CACHE" ]] && return 0
  # Copied CSVs (status.reason Copied) are left out; one line per CSV.
  CSV_CACHE="$(ocq get csv -A -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.spec.version}{"|"}{.status.phase}{"|"}{.metadata.namespace}{"|"}{.status.reason}{"\n"}{end}')" || return 1
  CSV_CACHE="$(awk -F'|' '$5 != "Copied"' <<<"$CSV_CACHE" | sort -u)"
}

check_operators() {
  load_csvs || { fail "cannot list ClusterServiceVersions: $(last_err)"; return; }
  local entry label prefix want need note match name ver phase ns
  for entry in "${OPERATORS[@]}"; do
    IFS='|' read -r label prefix want need note <<<"$entry"
    match="$(awk -F'|' -v p="$prefix" 'index($1, p) == 1' <<<"$CSV_CACHE" | head -1)"
    if [[ -z "$match" ]]; then
      if [[ "$need" == "required" ]]; then fail "$label not installed (no CSV ${prefix}*)${note:+ ($note)}"
      else info "$label not installed (optional${note:+: $note})"; fi
      continue
    fi
    IFS='|' read -r name ver phase ns _ <<<"$match"
    if [[ "$phase" != "Succeeded" ]]; then
      if [[ "$need" == "required" ]]; then fail "$label: $name in $ns is $phase"
      else warn "$label: $name in $ns is $phase"; fi
    elif [[ -n "$want" && "$ver" != "$want" ]]; then
      warn "$label: $name Succeeded, but version $ver differs from the pinned $want${note:+ ($note)}"
    else
      pass "$label: $name Succeeded in $ns${note:+ ($note)}"
    fi
  done
  local pending
  pending="$(ocq get installplan -A -o jsonpath='{range .items[?(@.spec.approved==false)]}{.metadata.namespace}{"/"}{.metadata.name}{": "}{.spec.clusterServiceVersionNames}{"\n"}{end}')"
  if [[ -n "$pending" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] && info "InstallPlan waiting for approval: $line (approve only versions that are mirrored and pinned)"
    done <<<"$pending"
  fi
}

check_servicemesh2() {
  load_csvs || { fail "cannot list ClusterServiceVersions: $(last_err)"; return; }
  local sm2
  sm2="$(awk -F'|' 'index($1, "servicemeshoperator.") == 1 {print $1 " in " $4}' <<<"$CSV_CACHE")"
  if [[ -n "$sm2" ]]; then
    fail "Service Mesh 2 is installed: $sm2 (it conflicts with the Gateway API implementation)"
    return
  fi
  if ocq get crd servicemeshcontrolplanes.maistra.io -o name >/dev/null 2>&1; then
    warn "no Service Mesh 2 operator, but the CRD servicemeshcontrolplanes.maistra.io is still there (left over?)"
  else
    pass "Service Mesh 2 not installed"
  fi
}

check_gatewayapi() {
  local crd missing=0
  for crd in gatewayclasses gateways httproutes grpcroutes referencegrants; do
    if ! ocq get crd "$crd.gateway.networking.k8s.io" -o name >/dev/null; then
      fail "CRD $crd.gateway.networking.k8s.io missing: $(last_err)"
      missing=1
    fi
  done
  [[ $missing -eq 0 ]] && pass "Gateway API CRDs present (gatewayclasses, gateways, httproutes, grpcroutes, referencegrants)"

  local base='{.spec.template.spec.containers[?(@.name=="ingress-operator")].env[?(@.name=="'
  local cat ver state
  cat="$(ocq get deployment ingress-operator -n openshift-ingress-operator -o jsonpath="${base}GATEWAY_API_OPERATOR_CATALOG\")].value}")"
  ver="$(ocq get deployment ingress-operator -n openshift-ingress-operator -o jsonpath="${base}GATEWAY_API_OPERATOR_VERSION\")].value}")"
  if [[ -n "$cat" ]]; then
    state="$(ocq get catalogsource "$cat" -n openshift-marketplace -o jsonpath='{.status.connectionState.lastObservedState}' 2>/dev/null)"
    if [[ "$state" == "READY" ]]; then
      pass "ingress operator expects Service Mesh 3 ($ver) from catalog '$cat': READY"
    else
      warn "ingress operator expects Service Mesh 3 ($ver) from catalog '$cat', which is ${state:-missing}; mirror servicemeshoperator3 $ver and see mirror/README.md (catalog source name)"
    fi
  else
    info "ingress operator names no Service Mesh 3 catalog (GATEWAY_API_OPERATOR_CATALOG unset)"
  fi

  local cond
  if cond="$(ocq get gatewayclass openshift-default -o jsonpath='{.status.conditions[?(@.type=="ControllerInstalled")].status} {.status.conditions[?(@.type=="ControllerInstalled")].message}' 2>/dev/null)"; then
    if [[ "$cond" == True* ]]; then pass "GatewayClass openshift-default: ${cond#True }"
    else warn "GatewayClass openshift-default: ControllerInstalled ${cond:-unknown}"; fi
  else
    info "GatewayClass openshift-default not created yet (stage 03)"
  fi
}

check_uwm() {
  local cfg
  cfg="$(ocq get configmap cluster-monitoring-config -n openshift-monitoring -o jsonpath='{.data.config\.yaml}' 2>/dev/null)"
  if grep -qE '^[[:space:]]*enableUserWorkload:[[:space:]]*true' <<<"$cfg"; then
    pass "enableUserWorkload: true in cluster-monitoring-config"
  else
    fail "user workload monitoring not enabled (cluster-monitoring-config, enableUserWorkload: true)"
    return
  fi
  local phases
  phases="$(ocq get pods -n openshift-user-workload-monitoring -l app.kubernetes.io/name=prometheus -o jsonpath='{range .items[*]}{.status.phase}{" "}{end}')"
  if [[ "$phases" == *Running* ]]; then pass "user workload Prometheus running"
  else warn "user workload Prometheus not running yet (pods: ${phases:-none})"; fi
}

check_mirror() {
  local sources topo
  sources="$(ocq get imagedigestmirrorsets -o jsonpath='{range .items[*]}{range .spec.imageDigestMirrors[*]}{.source}{"\n"}{end}{end}')" \
    || { fail "cannot list ImageDigestMirrorSets: $(last_err)"; return; }
  topo="$(ocq get infrastructure cluster -o jsonpath='{.status.controlPlaneTopology}')"
  if [[ -z "${sources//[$'\n']/}" ]]; then
    local icsp
    icsp="$(ocq get imagecontentsourcepolicy -o name 2>/dev/null | wc -l)"
    [[ "$icsp" -gt 0 ]] && info "$icsp ImageContentSourcePolicy object(s) found (deprecated; oc-mirror v2 generates ImageDigestMirrorSets)"
    if [[ "$topo" == "External" ]]; then
      warn "no ImageDigestMirrorSet in the cluster; with hosted control planes the mirrors are set on the HostedCluster (spec.imageContentSources): check there"
    elif [[ "$AIRGAPPED" == "true" ]]; then
      fail "no ImageDigestMirrorSet (apply idms-oc-mirror.yaml from oc-mirror, see mirror/README.md; on a connected cluster set AIRGAPPED=false)"
    else
      warn "no ImageDigestMirrorSet (fine on a connected cluster)"
    fi
    return
  fi
  local n reg need covered
  n="$(grep -c . <<<"$sources")"
  pass "$n mirror source(s) in ImageDigestMirrorSets"
  for entry in "registry.redhat.io|required" "nvcr.io|required" "registry.access.redhat.com|optional" "quay.io|optional" "docker.io|optional"; do
    IFS='|' read -r reg need <<<"$entry"
    covered="$(awk -v r="$reg" '$0 == r || index($0, r "/") == 1' <<<"$sources" | head -1)"
    if [[ -n "$covered" ]]; then
      pass "mirror covers $reg"
    elif [[ "$need" == "required" ]]; then
      warn "no mirror for $reg (images from it cannot be pulled on an air-gapped cluster)"
    else
      info "no mirror for $reg (needed only for optional images, see mirror/README.md)"
    fi
  done
}

check_catalogs() {
  local lines name state ready=0
  lines="$(ocq get catalogsource -n openshift-marketplace -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.connectionState.lastObservedState}{"\n"}{end}')" \
    || { fail "cannot list catalog sources: $(last_err)"; return; }
  while IFS='|' read -r name state; do
    [[ -z "$name" ]] && continue
    if [[ "$state" == "READY" ]]; then ready=$((ready + 1)); pass "catalog source $name READY"
    else warn "catalog source $name is ${state:-unknown}"; fi
  done <<<"$lines"
  [[ $ready -eq 0 ]] && fail "no catalog source is READY"
  for cs in "$CATALOG_SOURCE" "$CERTIFIED_CATALOG_SOURCE"; do
    [[ -z "$cs" ]] && continue
    grep -q "^$cs|READY$" <<<"$lines" || fail "catalog source $cs (set in the environment) is missing or not READY"
  done

  local pm
  pm="$("$OC" --request-timeout=90s get packagemanifests -n openshift-marketplace -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.status.catalogSource}{"|"}{range .status.channels[*]}{.name}{"="}{range .entries[*]}{.version}{","}{end}{";"}{end}{"\n"}{end}' 2>"$WORK/err")" \
    || { fail "cannot list package manifests: $(last_err)"; return; }
  local entry pkg channel ver kind need want_cs rows found where seg csname chans
  local -a segs
  for entry in "${PACKAGES[@]}"; do
    IFS='|' read -r pkg channel ver kind need <<<"$entry"
    want_cs="$CATALOG_SOURCE"; [[ "$kind" == "certified" ]] && want_cs="$CERTIFIED_CATALOG_SOURCE"
    rows="$(awk -F'|' -v p="$pkg" -v c="$want_cs" '$1 == p && (c == "" || $2 == c)' <<<"$pm")"
    found=""; where=""
    while IFS='|' read -r _ csname chans; do
      [[ -z "$csname" ]] && continue
      IFS=';' read -ra segs <<<"$chans"
      for seg in "${segs[@]}"; do
        if [[ "${seg%%=*}" == "$channel" && ",${seg#*=}" == *",$ver,"* ]]; then
          found="$csname"; break
        fi
      done
      [[ -n "$found" ]] && break
      where="${where:+$where, }$csname"
    done <<<"$rows"
    if [[ -n "$found" ]]; then
      pass "$pkg $ver (channel $channel) available in $found"
    elif [[ "$need" == "required" ]]; then
      fail "$pkg $ver (channel $channel) not found${where:+ (package found in: $where)}${want_cs:+ in catalog $want_cs}"
    else
      info "$pkg $ver (channel $channel) not found (optional)${where:+ (package found in: $where)}"
    fi
  done
}

check_storage() {
  local lines name prov def beta mode chosen=""
  lines="$(ocq get storageclass -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.provisioner}{"|"}{.metadata.annotations.storageclass\.kubernetes\.io/is-default-class}{"|"}{.metadata.annotations.storageclass\.beta\.kubernetes\.io/is-default-class}{"|"}{.volumeBindingMode}{"\n"}{end}')" \
    || { fail "cannot list storage classes: $(last_err)"; return; }
  while IFS='|' read -r name prov def beta mode; do
    [[ -z "$name" ]] && continue
    if [[ -n "$STORAGE_CLASS" ]]; then
      [[ "$name" == "$STORAGE_CLASS" ]] && chosen="$name|$prov|$mode"
    elif [[ "$def" == "true" || "$beta" == "true" ]]; then
      chosen="$name|$prov|$mode"
    fi
  done <<<"$lines"
  if [[ -z "$chosen" ]]; then
    if [[ -n "$STORAGE_CLASS" ]]; then fail "storage class $STORAGE_CLASS not found"
    else warn "no default storage class; set STORAGE_CLASS to the block storage class for the LokiStack and PostgreSQL"; fi
    return
  fi
  IFS='|' read -r name prov mode <<<"$chosen"
  if [[ "$prov" =~ (cephfs|nfs|efs|azurefile|file\.csi|noobaa|/obc) ]]; then
    warn "storage class $name ($prov) looks like file or object storage; the LokiStack and PostgreSQL want block storage"
  else
    local how="default class"
    [[ -n "$STORAGE_CLASS" ]] && how="from STORAGE_CLASS"
    pass "storage class $name ($prov, $mode, $how)"
  fi
}

check_rhoai() {
  if ! ocq get crd dscinitializations.dscinitialization.opendatahub.io -o name >/dev/null 2>&1; then
    info "OpenShift AI not installed yet (no DSCInitialization CRD)"
    return
  fi
  local v
  v="$(ocq get dscinitialization -o jsonpath='{range .items[*]}{.metadata.name}{" phase="}{.status.phase}{" Ready="}{.status.conditions[?(@.type=="Ready")].status}{"; "}{end}')"
  v="${v%; }"
  info "DSCInitialization: ${v:-none}"
  v="$(ocq get datasciencecluster -o jsonpath='{range .items[*]}{.metadata.name}{" phase="}{.status.phase}{" Ready="}{.status.conditions[?(@.type=="Ready")].status}{" KserveReady="}{.status.conditions[?(@.type=="KserveReady")].status}{" ModelsAsAServiceReady="}{.status.conditions[?(@.type=="ModelsAsAServiceReady")].status}{"; "}{end}' 2>/dev/null)"
  v="${v%; }"
  info "DataScienceCluster: ${v:-none}"
  v="$(ocq get gateway maas-default-gateway -n openshift-ingress -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}' 2>/dev/null)"
  info "Gateway openshift-ingress/maas-default-gateway: Programmed=${v:-not found}"
  if ocq get crd maasmodelrefs.maas.opendatahub.io -o name >/dev/null 2>&1; then
    v="$(ocq get maasmodelrefs -n "$MODEL_NAMESPACE" -o jsonpath='{range .items[*]}{.metadata.name}{"="}{.status.phase}{" "}{end}' 2>/dev/null)"
    v="${v% }"
    info "MaaSModelRefs in $MODEL_NAMESPACE: ${v:-none}"
  fi
}

check_devspaces() {
  local cc ns name
  cc="$(ocq get checlusters.org.eclipse.che -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"|"}{.status.chePhase}{"\n"}{end}' 2>/dev/null)"
  if [[ -z "${cc//[$'\n']/}" ]]; then
    info "no CheCluster (Dev Spaces not set up yet)"
    return
  fi
  local phase
  IFS='|' read -r ns name phase <<<"$(head -1 <<<"$cc")"
  info "CheCluster $ns/$name: ${phase:-unknown}"
  local cms
  cms="$(ocq get configmap -n "$ns" -l app.kubernetes.io/component=ca-bundle,app.kubernetes.io/part-of=che.eclipse.org -o jsonpath='{range .items[*]}{.metadata.name}{" "}{end}')"
  cms="${cms% }"
  info "CA bundle ConfigMaps merged into workspaces: ${cms:-none} (add the gateway CA here if it is private, see clients/cline/README.md)"
}

check_permissions() {
  local entry verb res ns rest answer
  local can_admin
  can_admin="$(ocq auth can-i '*' '*' --all-namespaces 2>/dev/null)"
  [[ "$can_admin" == "yes" ]] && info "caller has cluster-admin rights"
  # verb|resource|namespace (empty: cluster scope)|what needs it
  for entry in \
    "list|nodes||this script" \
    "list|clusterserviceversions.operators.coreos.com||this script, all namespaces" \
    "create|subscriptions.operators.coreos.com|openshift-operators|stage 00" \
    "create|imagedigestmirrorsets.config.openshift.io||mirror" \
    "create|datascienceclusters.datasciencecluster.opendatahub.io||stage 01" \
    "patch|oauths.config.openshift.io||stage 02" \
    "create|clusterrolebindings.rbac.authorization.k8s.io||stages 02, 06" \
    "create|gateways.gateway.networking.k8s.io|openshift-ingress|stage 03" \
    "create|secrets|openshift-ingress|stage 03, TLS Secret" \
    "create|llminferenceservices.serving.kserve.io|$MODEL_NAMESPACE|stage 04" \
    "create|maassubscriptions.maas.opendatahub.io|models-as-a-service|stage 05"; do
    IFS='|' read -r verb res ns rest <<<"$entry"
    if [[ "$res" == clusterserviceversions* ]]; then
      answer="$(ocq auth can-i "$verb" "$res" --all-namespaces 2>/dev/null)"
    elif [[ -n "$ns" ]]; then
      answer="$(ocq auth can-i "$verb" "$res" -n "$ns" 2>/dev/null)"
    else
      answer="$(ocq auth can-i "$verb" "$res" 2>/dev/null)"
    fi
    if [[ "$answer" == "yes" ]]; then
      pass "can $verb $res${ns:+ in $ns} ($rest)"
    elif [[ "$rest" == "this script"* ]]; then
      fail "cannot $verb $res${ns:+ in $ns}: results of this script are incomplete"
    else
      warn "cannot $verb $res${ns:+ in $ns} (needed for $rest)"
    fi
  done
}

# ---------------------------------------------------------------------------------------------
CUR="cluster"
echo "MaaS prerequisite check, $(date -u +%Y-%m-%dT%H:%M:%SZ), read-only"
if ! user="$(ocq whoami)"; then
  fail "not logged in or API not reachable: $(last_err)"
  exit 2
fi
server="$(ocq whoami --show-server)"
info "user $user on $server"

for id in "${ALL_CHECKS[@]}"; do
  CUR="$id"
  if should_run "$id"; then
    "check_$id"
  else
    printf '[SKIP] %-12s %s\n' "$id" "${DESCRIPTION[$id]}"
  fi
done

echo
echo "Summary: $N_PASS PASS, $N_WARN WARN, $N_FAIL FAIL, $N_INFO INFO"
if [[ ${#FINDINGS[@]} -gt 0 ]]; then
  printf '  %s\n' "${FINDINGS[@]}"
fi
[[ $N_FAIL -eq 0 ]]
