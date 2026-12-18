# Stage 06: usage logging and audit forwarding

Per-user usage records for showback, and a durable audit trail for API keys and administrative
changes: the LokiStack `usage`, MaaS usage logging into it, forwarding of maas-api events and API
audit events, and a console view for single records.

Status: `lokistack/` and the usage logging step drafted from the development cluster
configuration, server dry run on the development cluster. `logging-console/` tested on the
development cluster. `audit-forwarding/` drafted, to test (an equivalent runs on the development
cluster, see `NOTES.md`). `audit-forwarding-siem/` example, to test. `quota-showcase/` server dry
run, to test.

The runbook and test procedure for auditability are in
[docs/acceptance/auditability.md](../../docs/acceptance/auditability.md). The evidence export is
[scripts/audit-evidence.py](../../scripts/audit-evidence.py).

## Directories

| Directory | Content | Status |
| --- | --- | --- |
| `lokistack/base/` | LokiStack `usage` (1x.pico, tenant mode `openshift-logging`, OTLP stream labels) in `redhat-ods-monitoring`; S3 Secret template `loki-usage-s3` | dry run |
| `lokistack/custom-ca/` | `base/` plus trust for an S3 endpoint with an internal CA; CA ConfigMap template | dry run |
| `usage-logging/` | Merge patch for the MaaS `Config default`: `spec.usageLogging: true` | dry run |
| `logging-operator/` | Red Hat OpenShift Logging operator 6.6 (Namespace, OperatorGroup, Subscription); catalog source from `00-operators/catalog-source` | drafted, **to test** |
| `audit-forwarding/` | ClusterLogForwarder `maas-audit`: maas-api events and API audit events into the LokiStack `usage` | drafted, **to test** |
| `audit-forwarding-siem/` | Optional overlay: the same forwarder with an extra syslog output to a SIEM | example, **to test** |
| `logging-console/` | UIPlugin `logging`: the console view Observe > Logs for the LokiStack `usage` (needs the Cluster Observability Operator) | tested on the development cluster |
| `quota-showcase/` | **Temporary, unauthenticated** Route to the live Limitador counters for a demonstration | server dry run; **to test** |

## Prerequisites

- Stage 00: Loki Operator (`stable-6.6`), OpenTelemetry and Cluster Observability Operator
  `Succeeded`.
- Stage 01: DSCInitialization with monitoring (the namespace `redhat-ods-monitoring` exists).
- Stage 03 complete: MaaS `Config default` exists (`ModelsAsAServiceReady=True`).
- An S3 bucket for the LokiStack, its endpoint and credentials, and a block storage class.
- For audit forwarding: the `cluster-logging` operator package in the mirror. It is not part of
  the MaaS prerequisites; add it to the ImageSetConfiguration (channel `stable-6.6`, matching the
  Loki operator).
- Decisions with your data protection officer: usage logging records the user ID per request;
  `captureUser` (stage 03 telemetry) adds the user ID to metrics.
- Retention: by default the LokiStack keeps logs as long as the object storage keeps them. Set
  `spec.limits.global.retention.days` (and per tenant, if audit records must be kept longer than
  usage records) to the retention your policies require. **To test.**
- Optional: an API server audit profile that records request bodies (see `NOTES.md`).

## Placeholders

| Placeholder | File | Meaning |
| --- | --- | --- |
| `<bucket-name>` | `lokistack/base/s3-secret-template.yaml` | S3 bucket for the LokiStack |
| `<s3-endpoint>` | `lokistack/base/s3-secret-template.yaml` | S3 endpoint host (and port), used as `https://<s3-endpoint>` |
| `<access-key-id>`, `<secret-access-key>` | `lokistack/base/s3-secret-template.yaml` | S3 credentials |
| `block-storage` | `lokistack/base/lokistack.yaml` | Block storage class for the LokiStack volumes |
| `<PEM CA chain of the S3 endpoint>` | `lokistack/custom-ca/s3-ca-configmap-template.yaml` | CA chain of an S3 endpoint with an internal CA |
| `tls://siem.corp.example.com:6514` | `audit-forwarding-siem/kustomization.yaml` | SIEM syslog receiver |
| `<PEM CA chain of the SIEM receiver>` | `audit-forwarding-siem/siem-ca-configmap.template.yaml` | CA chain of the SIEM receiver |
| `192.0.2.0/24` | `quota-showcase/route.yaml` | Source addresses allowed to reach the showcase Route |

## Apply

Manual:

1. S3 Secret (and for an internal CA the CA ConfigMap) from the templates:

   ```bash
   oc create secret generic loki-usage-s3 -n redhat-ods-monitoring \
     --from-literal=bucketnames=<bucket-name> --from-literal=endpoint=https://<s3-endpoint> \
     --from-literal=access_key_id=<access-key-id> --from-literal=access_key_secret=<secret-access-key>
   oc create configmap loki-usage-s3-ca -n redhat-ods-monitoring --from-file=ca.crt=<s3-ca-chain.pem>   # custom-ca only
   ```

2. LokiStack, and wait until it is ready (about 4 minutes on the development cluster):

   ```bash
   oc apply -k manifests/06-usage-logging/lokistack/base        # or lokistack/custom-ca
   oc wait lokistack usage -n redhat-ods-monitoring --for=condition=Ready --timeout=15m
   ```

3. MaaS usage logging (manual patch on the operator-created `Config default`), only after
   step 2:

   ```bash
   oc patch config.maas.opendatahub.io default --type merge \
     --patch-file manifests/06-usage-logging/usage-logging/usage-logging-patch.yaml
   ```

4. Optional, audit forwarding: logging operator, InstallPlan approval, forwarder.

   ```bash
   oc kustomize manifests/06-usage-logging/logging-operator      # review
   oc apply -k manifests/06-usage-logging/logging-operator
   oc get installplan -n openshift-logging                       # approve the plan for cluster-logging.v6.6.3
   oc patch installplan <name> -n openshift-logging --type merge -p '{"spec":{"approved":true}}'
   oc get csv -n openshift-logging
   oc apply -k manifests/06-usage-logging/audit-forwarding       # or audit-forwarding-siem
   ```

   For the SIEM overlay, replace the URL and create the CA ConfigMap first
   (`siem-ca-configmap.template.yaml`).

5. Optional, console view (Cluster Observability Operator from stage 00):

   ```bash
   oc apply -k manifests/06-usage-logging/logging-console
   ```

6. Optional, temporary quota showcase. Anyone who can reach the router sees user IDs and their
   quota use: use test users, set the `ip_whitelist` annotation to the presenter's addresses (or
   remove it), and delete the Route afterwards. Details and limits: `NOTES.md`.

   ```bash
   oc apply -k manifests/06-usage-logging/quota-showcase
   oc delete -k manifests/06-usage-logging/quota-showcase    # when the showcase is over
   ```

GitOps (Argo CD):

- Application `06-lokistack`: path `lokistack/base` (or `custom-ca`). The S3 Secret and CA
  ConfigMap stay manual or come from your secret management.
- Step 3 stays a manual patch on an operator-created object.
- Application `06-audit`: paths `logging-operator/`, then (after the InstallPlan approval)
  `audit-forwarding/` and `logging-console/`; use `SkipDryRunOnMissingResource=true` for the
  forwarder and UIPlugin CRDs.
- `quota-showcase/` is temporary: apply it by hand, not through GitOps.

## Verify

```bash
oc get lokistack usage -n redhat-ods-monitoring -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
oc get pods -n redhat-ods-monitoring | grep usage-
oc get config.maas.opendatahub.io default -o jsonpath='{.spec.usageLogging}{"\n"}'
oc get envoyfilter maas-model-access-logs -n openshift-ingress
oc get opentelemetrycollector usage-logs -n redhat-ods-monitoring
```

Expected: LokiStack `Ready=True`; the `usage-*` pods (distributor, ingester, querier,
query-frontend, gateway, compactor, index-gateway) run; `usageLogging` is `true`; the
EnvoyFilter and the collector exist. After a model request, one record appears in the
`application` tenant, with `user_id`, `groups`, `subscription`, `model`, `response_code` and the
token counts:

```bash
LOKI=https://$(oc get route usage -n redhat-ods-monitoring -o jsonpath='{.spec.host}')
curl -sG -H "Authorization: Bearer $(oc whoami -t)" \
  "$LOKI/api/logs/v1/application/loki/api/v1/query_range" \
  --data-urlencode 'query={service_name="models-as-a-service"}' \
  --data-urlencode "start=$(date -d '-1 hour' +%s)000000000"
```

Audit forwarding (**to test** with this manifest):

```bash
oc get clusterlogforwarder maas-audit -n openshift-logging \
  -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.message}{"\n"}{end}'
oc get pods -n openshift-logging                              # collector DaemonSet maas-audit
curl -sG -H "Authorization: Bearer $(oc whoami -t)" \
  "$LOKI/api/logs/v1/application/loki/api/v1/query_range" \
  --data-urlencode 'query={kubernetes_container_name="maas-api"} |= "API key"' \
  --data-urlencode "start=$(date -d '-1 hour' +%s)000000000"
```

Expected: the forwarder reports `Ready=True`; collector pods run on every node. After an API key
is created, the event appears in the LokiStack within a minute.

Console view:

```bash
oc get uiplugin logging -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.message}{"\n"}{end}'
# expected: Reconciled=True, Available=True, Degraded=False; reload the console afterwards
```

Quota showcase:

```bash
H=https://$(oc get route limitador-counters-showcase -n kuadrant-system -o jsonpath='{.spec.host}')
# one table per Limitador namespace (one per model route); the "/" in the name must be sent as %2F
oc get cm limitador-limits-config-limitador -n kuadrant-system -o jsonpath='{.data.*}' \
  | grep -o 'namespace: .*' | awk '{print $2}' | sort -u | while read -r ns; do
  echo "== $ns"
  curl -s "$H/counters/${ns//\//%2F}" | python3 manifests/06-usage-logging/quota-showcase/show-counters.py
done
curl -s -o /dev/null -w '%{http_code}\n' -X POST "$H/report"   # expected: 503, not forwarded
```

Example output (development cluster, through a port-forward):

```
SUBSCRIPTION   USER         MODEL                  WINDOW       USED       LIMIT  USED% RESET_IN_S
team-b         <user>       gemma-4-31b-l40s       24h          1228     5000000   0.0%      13408
```

**To test** through the Route: `POST /report` must not be forwarded.

### Read the records in the web console

`logging-console/` adds the logging view of the Cluster Observability Operator to the web console
and points it at the LokiStack `usage`. The view is **Observe > Logs** in the Administrator
perspective. It queries the LokiStack with the token of the logged-in user: cluster
administrators see every tenant, other users need the ClusterRoles
`cluster-logging-application-view` or `cluster-logging-audit-view`, which the operator creates.
The records contain user names: grant these roles only to auditors.

How to use the page:

1. Choose the tenant in **Select a tenant** (`application` for usage records and maas-api events,
   `audit` for API audit events) and a time range (up to **Last 2 weeks**, or a custom range).
2. Click **Show Query**, replace the query with one of the queries below and click **Run Query**.
3. Expand a row to see every field of the record, sorted by name. **Export as CSV** saves the
   current result with one column per field.

Each record is one row. Verified on the development cluster (Cluster Observability Operator 1.5.6,
logging view 6.2):

| Question | Tenant | Query |
| --- | --- | --- |
| All model requests | `application` | `{log_type="application", service_name="models-as-a-service"}` |
| Requests of one user | `application` | `{log_type="application", service_name="models-as-a-service"} \| user_id="<user>"` |
| Requests of one subscription or model | `application` | `{log_type="application", service_name="models-as-a-service"} \| subscription="team-a"` (or `\| model=~".*<model>"`) |
| Rejected requests (no key, revoked key, rate limit) | `application` | `{log_type="application", service_name="models-as-a-service"} \| response_code=~"401\|403\|429"` |
| API key events (created, revoked, bulk revoked) | `application` | `{log_type="application", kubernetes_namespace_name="redhat-ai-gateway-infra", kubernetes_container_name="maas-api"} \|= "API key" \| json \| line_format "{{.message}}"` |
| Changes to MaaS and model objects, with user | `audit` | `{log_type="audit"} \| json \| objectRef_apiGroup=~"maas.opendatahub.io\|serving.kserve.io" \| line_format "{{.verb}} {{.objectRef_resource}}/{{.objectRef_name}} in {{.objectRef_namespace}} by {{.user_username}}: {{.responseStatus_code}}"` |

In the table, `\|` stands for `|`. Notes:

- Usage records carry the fields `user_id`, `groups`, `subscription`, `model`, `response_code` and
  `tokens_prompt`, `tokens_completion`, `tokens_total`. The log line itself only holds the response
  code and the path. `model` holds the full model path, hence the regular expression. `-` in the
  token fields means the response carried no token count (for example a streamed request without
  `stream_options.include_usage`).
- API key events name the key ID (`keyId` or `id`), not the user: maas-api hashes user names. The
  key ID links an event to its owner in the key store (`key-trail.csv` of the evidence script does
  this join).
- The `audit` tenant is empty on hosted control planes (see `NOTES.md`). Groups and users are in
  `user.openshift.io`, RBAC in `rbac.authorization.k8s.io`; extend the `objectRef_apiGroup`
  expression to see them.
- The view loads 100 records at a time (`spec.logging.logsLimit` of the UIPlugin changes it); at
  the end of the table, **More data available, Click to load** loads the next ones. **Export as
  CSV** saves the records loaded so far. The console is for looking things up; for evidence that
  covers a whole period, use the evidence script.

## Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| LokiStack `Degraded`, "Invalid object storage secret contents" | Missing or misspelled keys, or `endpoint` with a path | Use exactly `bucketnames`, `endpoint`, `access_key_id`, `access_key_secret`; endpoint without path |
| Ingester or compactor logs show `x509: certificate signed by unknown authority` | S3 endpoint with an internal CA | Use `lokistack/custom-ca` with the CA ConfigMap |
| LokiStack pods `Pending` | Storage class missing or wrong | Set `storageClassName` to an existing block storage class |
| No usage records after step 3 | LokiStack not `Ready` before `usageLogging: true`, or no requests since | Check the collector `usage-logs` logs in `redhat-ods-monitoring`; send a request |
| `key_id` and `key_name` are `-` in usage records | Known with Connectivity Link 1.4.4 (see `NOTES.md`) | None; the key ID is in the maas-api events |
| Subscription `cluster-logging` does not install, OperatorGroup error `TooManyOperatorGroups` | `openshift-logging` already had an OperatorGroup with another name | Keep one OperatorGroup: delete the extra one or skip `operatorgroup.yaml` |
| Forwarder not `Ready`, authorization errors | ClusterRoleBindings for the collector missing | Apply `audit-forwarding/` again; the logging operator creates the ClusterRoles |
| `audit` tenant empty | Hosted control planes: the API audit logs are on the management cluster | See "Hosted control planes" in `NOTES.md` |
| Showcase returns HTTP 404 with an empty body | Namespace missing in the path or `/` not encoded as `%2F` | Use `/counters/<namespace>%2F<route>` |

Design notes, audit background and observations: [`NOTES.md`](NOTES.md).
