#!/bin/bash
# provision-openshift-projects.sh
# Creates team projects on the OpenShift cluster from projects.csv:
#   name,team_group,environment,cpu,memory,pods
# Needs: oc logged in as cluster-admin.
# SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.

CSV=${1:-projects.csv}
INGRESS_NS=openshift-ingress
MONITORING_NS=openshift-monitoring

if ! oc whoami >/dev/null 2>&1; then
  echo "not logged in"; exit 1
fi

tail -n +2 "$CSV" | while IFS=, read -r NAME GROUP ENVIRONMENT CPU MEM PODS; do
  echo "=== $NAME (group $GROUP, env $ENVIRONMENT)"

  if oc get project "$NAME" >/dev/null 2>&1; then
    echo "project exists, updating"
  else
    oc new-project "$NAME" --display-name="$NAME ($ENVIRONMENT)" --description="Team $GROUP"
    sleep 3
  fi

  oc label namespace "$NAME" environment="$ENVIRONMENT" team="$GROUP" --overwrite

  # quota (delete and recreate, oc create fails if it exists)
  oc delete quota team-quota -n "$NAME" --ignore-not-found
  oc create quota team-quota -n "$NAME" \
    --hard=requests.cpu=$CPU,requests.memory=$MEM,limits.cpu=$((CPU*2)),limits.memory=$MEM,pods=$PODS

  # limit range
  cat <<EOF | oc apply -n "$NAME" -f -
apiVersion: v1
kind: LimitRange
metadata:
  name: defaults
spec:
  limits:
  - type: Container
    default:
      cpu: 500m
      memory: 512Mi
    defaultRequest:
      cpu: 100m
      memory: 256Mi
EOF

  # rbac
  oc adm policy add-role-to-group admin "$GROUP" -n "$NAME"
  if [ "$ENVIRONMENT" == "prod" ]; then
    oc adm policy remove-role-from-group admin "$GROUP" -n "$NAME"
    oc adm policy add-role-to-group edit "$GROUP" -n "$NAME"
    oc adm policy add-role-to-group view ops-oncall -n "$NAME"
  fi

  # network policies: deny all, allow same namespace, ingress controller and monitoring
  cat <<EOF | oc apply -n "$NAME" -f -
kind: NetworkPolicy
apiVersion: networking.k8s.io/v1
metadata:
  name: default-deny
spec:
  podSelector: {}
  policyTypes: [Ingress]
---
kind: NetworkPolicy
apiVersion: networking.k8s.io/v1
metadata:
  name: allow-same-namespace
spec:
  podSelector: {}
  ingress:
  - from:
    - podSelector: {}
---
kind: NetworkPolicy
apiVersion: networking.k8s.io/v1
metadata:
  name: allow-from-ingress
spec:
  podSelector: {}
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: $INGRESS_NS
---
kind: NetworkPolicy
apiVersion: networking.k8s.io/v1
metadata:
  name: allow-from-monitoring
spec:
  podSelector: {}
  ingress:
  - from:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: $MONITORING_NS
EOF

  echo "$NAME done"
done

echo "All projects processed."
