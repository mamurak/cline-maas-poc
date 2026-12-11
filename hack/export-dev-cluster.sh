#!/usr/bin/env bash
# Exports the configuration of a development cluster into reference/dev-cluster/ for reference.
#
# Read-only: uses "oc get" only. Requires oc (logged in), python3 and PyYAML.
# Cleans every object before writing it:
#   - drops status and server-generated metadata (uid, resourceVersion, managedFields, ...);
#   - drops OLM, SCC and pod-security labels and annotations;
#   - replaces the cluster domains with example.com and private IPv4 addresses with 192.0.2.x;
#   - replaces passwords, secrets and tokens with CHANGE-ME-... placeholders.
# Review the diff before committing: the denylist hooks still apply.
#
# Usage: hack/export-dev-cluster.sh [output-dir]
set -euo pipefail

repo="$(git rev-parse --show-toplevel)"
out="${1:-$repo/reference/dev-cluster}"

python3 -c 'import yaml' 2>/dev/null || { echo "PyYAML is required (pip install pyyaml)" >&2; exit 1; }
oc whoami >/dev/null

apps_domain="$(oc get ingresses.config cluster -o jsonpath='{.spec.domain}')"
base_domain="$(oc get dns.config cluster -o jsonpath='{.spec.baseDomain}')"

# file | resource | name | namespace (empty for cluster-scoped)
# Several lines with the same file become one multi-document YAML file, in this order.
read -r -d '' objects <<'EOF' || true
operators/redhat-ods-operator.yaml|namespace|redhat-ods-operator|
operators/redhat-ods-operator.yaml|operatorgroup|-|redhat-ods-operator
operators/redhat-ods-operator.yaml|subscription.operators.coreos.com|rhods-operator|redhat-ods-operator
operators/rhcl-operator.yaml|subscription.operators.coreos.com|rhcl-operator|openshift-operators
operators/cluster-observability-operator.yaml|namespace|openshift-cluster-observability-operator|
operators/cluster-observability-operator.yaml|operatorgroup|-|openshift-cluster-observability-operator
operators/cluster-observability-operator.yaml|subscription.operators.coreos.com|cluster-observability-operator|openshift-cluster-observability-operator
operators/leader-worker-set.yaml|namespace|openshift-lws-operator|
operators/leader-worker-set.yaml|operatorgroup|-|openshift-lws-operator
operators/leader-worker-set.yaml|subscription.operators.coreos.com|leader-worker-set|openshift-lws-operator
operators/cert-manager.yaml|namespace|cert-manager-operator|
operators/cert-manager.yaml|operatorgroup|-|cert-manager-operator
operators/cert-manager.yaml|subscription.operators.coreos.com|openshift-cert-manager-operator|cert-manager-operator
operators/nfd.yaml|namespace|openshift-nfd|
operators/nfd.yaml|operatorgroup|-|openshift-nfd
operators/nfd.yaml|subscription.operators.coreos.com|nfd|openshift-nfd
operators/gpu-operator.yaml|namespace|nvidia-gpu-operator|
operators/gpu-operator.yaml|operatorgroup|-|nvidia-gpu-operator
operators/gpu-operator.yaml|subscription.operators.coreos.com|gpu-operator-certified|nvidia-gpu-operator
operators/odf.yaml|namespace|openshift-storage|
operators/odf.yaml|operatorgroup|-|openshift-storage
operators/odf.yaml|subscription.operators.coreos.com|odf-operator|openshift-storage
operators/devspaces.yaml|subscription.operators.coreos.com|devspaces|openshift-operators
operators/gitops.yaml|namespace|openshift-gitops-operator|
operators/gitops.yaml|operatorgroup|-|openshift-gitops-operator
operators/gitops.yaml|subscription.operators.coreos.com|openshift-gitops-operator|openshift-gitops-operator
operators/rhbk.yaml|namespace|keycloak|
operators/rhbk.yaml|operatorgroup|-|keycloak
operators/rhbk.yaml|subscription.operators.coreos.com|rhbk-operator|keycloak
operators/opentelemetry.yaml|namespace|openshift-opentelemetry-operator|
operators/opentelemetry.yaml|operatorgroup|-|openshift-opentelemetry-operator
operators/opentelemetry.yaml|subscription.operators.coreos.com|opentelemetry-product|openshift-opentelemetry-operator
operators/loki.yaml|namespace|openshift-operators-redhat|
operators/loki.yaml|operatorgroup|-|openshift-operators-redhat
operators/loki.yaml|subscription.operators.coreos.com|loki-operator|openshift-operators-redhat
operators/tempo.yaml|namespace|openshift-tempo-operator|
operators/tempo.yaml|operatorgroup|-|openshift-tempo-operator
operators/tempo.yaml|subscription.operators.coreos.com|tempo-product|openshift-tempo-operator
gpu/nodefeaturediscovery.yaml|nodefeaturediscovery|nfd-instance|openshift-nfd
gpu/clusterpolicy.yaml|clusterpolicy.nvidia.com|gpu-cluster-policy|
storage/storagecluster.yaml|storagecluster|ocs-storagecluster|openshift-storage
devspaces/checluster.yaml|checluster|devspaces|openshift-operators
identity/keycloak.yaml|keycloak|keycloak|keycloak
identity/keycloak.yaml|keycloakrealmimport|sso|keycloak
identity/oauth.yaml|oauth.config.openshift.io|cluster|
identity/groups.yaml|group.user.openshift.io|rhoai-admins|
identity/groups.yaml|group.user.openshift.io|admins|
identity/groups.yaml|group.user.openshift.io|team-a|
identity/groups.yaml|group.user.openshift.io|team-b|
rhoai/dscinitialization.yaml|dscinitialization|default-dsci|
rhoai/datasciencecluster.yaml|datasciencecluster|default-dsc|
maas/operator-created.yaml|config.maas.opendatahub.io|default|
maas/operator-created.yaml|maastenantconfig.maas.opendatahub.io|default-tenant|models-as-a-service
maas/operator-created.yaml|aitenant.maas.opendatahub.io|models-as-a-service|ai-tenants
maas/operator-created.yaml|gatewayclass.gateway.networking.k8s.io|data-science-gateway-class|
maas/operator-created.yaml|gateway.gateway.networking.k8s.io|data-science-gateway|openshift-ingress
maas/kuadrant.yaml|namespace|kuadrant-system|
maas/kuadrant.yaml|kuadrant.kuadrant.io|kuadrant|kuadrant-system
maas/kuadrant.yaml|authorino.operator.authorino.kuadrant.io|authorino|kuadrant-system
maas/kuadrant.yaml|service|authorino-authorino-authorization|kuadrant-system
maas/gateway.yaml|gatewayclass.gateway.networking.k8s.io|openshift-default|
maas/gateway.yaml|configmap|maas-gateway-options|openshift-ingress
maas/gateway.yaml|gateway.gateway.networking.k8s.io|maas-default-gateway|openshift-ingress
maas/postgres.yaml|persistentvolumeclaim|postgres-data|redhat-ods-applications
maas/postgres.yaml|service|postgres|redhat-ods-applications
maas/postgres.yaml|deployment|postgres|redhat-ods-applications
monitoring/cluster-monitoring-config.yaml|configmap|cluster-monitoring-config|openshift-monitoring
monitoring/usage-logging.yaml|objectbucketclaim.objectbucket.io|loki-usage|redhat-ods-monitoring
monitoring/usage-logging.yaml|lokistack.loki.grafana.com|usage|redhat-ods-monitoring
monitoring/tracing.yaml|clusterrole.rbac.authorization.k8s.io|rhoai-traces-writer|
monitoring/tracing.yaml|clusterrolebinding.rbac.authorization.k8s.io|rhoai-traces-writer|
rhoai/odh-dashboard-config.yaml|odhdashboardconfig|odh-dashboard-config|redhat-ods-applications
rhoai/auth.yaml|auth.services.platform.opendatahub.io|auth|
EOF

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

while IFS='|' read -r file resource name ns; do
  [[ -z "$file" ]] && continue
  nsarg=()
  [[ -n "$ns" ]] && nsarg=(-n "$ns")
  if [[ "$name" == "-" ]]; then
    # OperatorGroups have generated names: take the one in the namespace.
    json="$(oc get "$resource" "${nsarg[@]}" -o json | python3 -c 'import json,sys; i=json.load(sys.stdin)["items"]; print(json.dumps(i[0]) if i else "")')"
  else
    json="$(oc get "$resource" "$name" "${nsarg[@]}" -o json 2>/dev/null || true)"
  fi
  if [[ -z "$json" ]]; then
    echo "skip: $resource $name ${ns:+-n $ns} (not found)" >&2
    continue
  fi
  mkdir -p "$tmp/$(dirname "$file")"
  printf '%s\n' "$json" | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)))' >> "$tmp/$file.jsonl"
done <<< "$objects"

APPS_DOMAIN="$apps_domain" BASE_DOMAIN="$base_domain" python3 - "$tmp" "$out" <<'PY'
import json, os, re, sys, pathlib, yaml

src, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
apps, base = os.environ["APPS_DOMAIN"], os.environ["BASE_DOMAIN"]

DROP_META = {"uid", "resourceVersion", "generation", "creationTimestamp", "managedFields",
             "selfLink", "ownerReferences", "finalizers", "generateName", "deletionTimestamp"}
DROP_KEY = re.compile(r"^(olm\.|operators\.coreos\.com/|operatorframework\.io/|kubernetes\.io/metadata\.name$"
                      r"|pod-security\.kubernetes\.io/|security\.openshift\.io/|openshift\.io/sa\.scc\."
                      r"|kubectl\.kubernetes\.io/last-applied-configuration$|che\.eclipse\.org/checluster-defaults-cleanup$"
                      r"|openshift\.io/requester$|capability\.openshift\.io/|include\.release\.openshift\.io/"
                      r"|release\.openshift\.io/|platform\.opendatahub\.io/instance\.(uid|generation)$"
                      r"|deployment\.kubernetes\.io/revision$|pv\.kubernetes\.io/|volume\.beta\.kubernetes\.io/"
                      r"|volume\.kubernetes\.io/|service\.(alpha|beta)\.openshift\.io/serving-cert-signed-by$|extensions\.kuadrant\.io/trigger-|loki\.grafana\.com/rulesDiscoveredAt$)")
SECRET_KEYS = {"secret", "password", "token", "secretData", "credentialData", "hashedSaltedValue", "salt"}
IPV4 = re.compile(r"\b(10\.\d{1,3}\.\d{1,3}\.\d{1,3}|172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3})\b")

EMAIL = re.compile(r"^([A-Za-z0-9._%+-]+)@[A-Za-z0-9.-]+$")

def scrub_str(s):
    s = s.replace(apps, "apps.example.com").replace(base, "example.com")
    s = EMAIL.sub(r"\1@example.com", s)
    return IPV4.sub("192.0.2.10", s)

def scrub(o, key=None, parent=None):
    if isinstance(o, dict):
        # Nested empty status stubs (for example in PVC templates) are noise.
        return {k: scrub(v, k, key) for k, v in o.items() if not (k == "status" and v == {})}
    if isinstance(o, list):
        if key == "credentials":
            # Keycloak user credentials: keep the type, replace the value.
            return [{**{k: v for k, v in c.items() if k in ("type", "temporary")}, "value": "CHANGE-ME-password"}
                    for c in o if isinstance(c, dict)]
        return [scrub(v, key, parent) for v in o]
    if isinstance(o, str):
        if key in SECRET_KEYS:
            return f"CHANGE-ME-{key}"
        return scrub_str(o)
    return o

def clean(obj):
    obj.pop("status", None)
    meta = obj.get("metadata", {})
    for k in DROP_META:
        meta.pop(k, None)
    for field in ("labels", "annotations"):
        d = {k: v for k, v in (meta.get(field) or {}).items() if not DROP_KEY.match(k)}
        if d:
            meta[field] = d
        else:
            meta.pop(field, None)
    if obj.get("kind") == "Namespace":
        obj.pop("spec", None)
    if obj.get("kind") == "OperatorGroup":
        # OLM-generated names carry a random suffix; use the namespace name, as a GitOps manifest would.
        meta["name"] = meta.get("namespace", meta["name"])
    spec = obj.get("spec") or {}
    if obj.get("kind") == "Service":
        # Cluster-assigned addresses.
        for k in ("clusterIP", "clusterIPs", "ipFamilies", "ipFamilyPolicy", "internalTrafficPolicy", "sessionAffinity"):
            spec.pop(k, None)
    if obj.get("kind") == "PersistentVolumeClaim":
        spec.pop("volumeName", None)
    if obj.get("kind") == "ObjectBucketClaim":
        # Generated bucket name and binding, filled in by the provisioner.
        for k in ("bucketName", "objectBucketName"):
            spec.pop(k, None)
    if obj.get("kind") == "Deployment":
        (spec.get("template", {}).get("metadata", {}).get("annotations") or {}).pop("kubectl.kubernetes.io/restartedAt", None)
    order = ["apiVersion", "kind", "metadata", "spec"]
    obj = {k: obj[k] for k in order if k in obj} | {k: v for k, v in obj.items() if k not in order}
    return scrub(obj)

class Dumper(yaml.SafeDumper):
    pass
def str_presenter(d, s):
    return d.represent_scalar("tag:yaml.org,2002:str", s, style="|" if "\n" in s else None)
Dumper.add_representer(str, str_presenter)

for jl in sorted(src.rglob("*.jsonl")):
    rel = jl.relative_to(src).with_suffix("")
    docs = [clean(json.loads(line)) for line in jl.read_text().splitlines() if line.strip()]
    target = out / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    header = ("# Exported from the development cluster by hack/export-dev-cluster.sh. Reference only:\n"
              "# cleaned of status, generated metadata, domains and secrets. Not a stage manifest.\n")
    body = "---\n".join(yaml.dump(d, Dumper=Dumper, sort_keys=False, width=120) for d in docs)
    target.write_text(header + "---\n" + body)
    print(f"wrote {target.relative_to(out.parent.parent) if out.parent.parent in target.parents else target}")
PY
