# Stage 06: notes

Design reasoning, background and development cluster observations for
[the stage README](README.md).

## LokiStack and usage logging

Order: the LokiStack `usage` must exist in the MaaS monitoring namespace before
`Config default spec.usageLogging: true`. The MaaS usage-logs collector exports to
`https://usage-gateway-http.<monitoring namespace>.svc:8080/api/logs/v1/application/otlp`, so the
name `usage` and the namespace `redhat-ods-monitoring` are fixed. Source:
`red-hat-data-services/models-as-a-service`, branch `rhoai-3.5` (commit `bc2f5786`),
`deployment/components/observability/usage-logs/otel-collector.yaml`; the controller side is
`maas-controller/pkg/controller/maas/self_deployment_controller.go` (`ensureUsageLogs`,
`ensureUsageLogsEnvoyFilter`). The `Config` CRD defaults `usageLogging` to `false` and notes that
enabling it logs identity attributes per request (`api/maas/v1alpha1/config_types.go`).

The tenancy proxy of the usage logs uses `registry.redhat.io/ubi9/python-312` by digest. On the
development cluster that digest is in the `relatedImages` of `rhods-operator.3.5.2`, so oc-mirror
mirrors it with the operator.

S3 Secret keys: `bucketnames`, `endpoint`, `access_key_id`, `access_key_secret`, optional
`region` and `forcepathstyle` (defaults to path style for endpoints outside `amazonaws.com`).
Source: `openshift/loki`, branch `release-6.6` (commit `13d1b9e5`),
`operator/internal/manifests/storage/var.go` and
`operator/internal/handlers/internal/storage/secrets.go`. `spec.storage.tls` takes a ConfigMap
name and key (`caName`, `caKey`, default key `service-ca.crt`; `operator/api/loki/v1/lokistack_types.go`).

Enabled on the development cluster on 10 December 2026:

1. Loki operator `stable-6.6`, pinned.
2. Object storage: an ObjectBucketClaim `loki-usage` on the OpenShift Data Foundation Multicloud
   Object Gateway (`reference/dev-cluster/monitoring/usage-logging.yaml`; dev-only). The Secret
   `loki-usage-s3` was built from the claim's ConfigMap and Secret. The endpoint is the in-cluster
   `s3.openshift-storage.svc`, so the development LokiStack trusts the service CA through the
   ConfigMap `openshift-service-ca.crt` (`spec.storage.tls.caName`). The target uses its own S3
   endpoint: `lokistack/base` (publicly trusted or cluster-trusted certificate) or
   `lokistack/custom-ca`.
3. LokiStack `usage` in `redhat-ods-monitoring`, size `1x.pico`, tenant mode
   `openshift-logging`, OTLP stream labels `service.name`, `subscription`, `model`,
   `response_type` and `kubernetes_namespace_name`. Ready after about 4 minutes.
4. MaaS `Config default`: `spec.usageLogging: true`. The controller created the EnvoyFilter
   `maas-model-access-logs`, the OpenTelemetry collector `usage-logs`, the tenancy proxy and the
   Perses dashboards `dashboard-4-maas-usage-logs-admin` and `dashboard-5-maas-usage-logs`.

Result: every inference request produces one record in the LokiStack (`application` tenant),
with `user_id`, `groups`, `subscription`, `model`, `response_code` and the prompt, completion and
total tokens, including streamed requests with `include_usage`. No prompt content.

To test: `key_id` and `key_name` are `-` for requests made with an API key. The access log reads
them from the wasm filter state (`wasm.kuadrant.auth.identity.keyId`), which stays empty with
Connectivity Link 1.4.4, although the gateway AuthPolicy exposes `keyId` and `keyName`. Expected:
the API key ID and name. Source: `red-hat-data-services/models-as-a-service`, branch
`rhoai-3.5`, `deployment/components/observability/usage-logs/envoy-otel-access-log.yaml`.

## Personal data: usage logging and captureUser

- `usageLogging: true` writes the user ID, groups, subscription and token counts of every request
  to the LokiStack. This is what per-user showback (`scripts/showback/`) and the auditability
  evidence need.
- `captureUser` in the `MaasTenantConfig` (stage 03 `maas-telemetry/`) adds a `user` label to
  the Limitador metrics. The CRD defaults it to `false` and warns about data protection
  implications. Per-user metrics are convenient for dashboards but create one time series per
  user in Prometheus and copy the user ID into a second store with its own retention. This
  repository sets `false`; the development cluster runs `true`. Decide both settings with the
  data protection officer, together with the LokiStack retention.

## Why audit forwarding is needed

Verified on a development cluster (OpenShift 4.22, OpenShift AI 3.5.2) and against
`red-hat-data-services/models-as-a-service`, branch `rhoai-3.5` (commit `a3e21ea1`):

- **The key store keeps the state of a key, not its history.** Table `api_keys` has `created_at`,
  `expires_at`, `last_used_at` and `status`. Revoking sets `status = 'revoked'`; there is no
  revocation time and no revoking user (`maas-api/internal/api_keys/store_postgres.go`).
- **maas-api logs every key event.** `Created API key` (key ID, key prefix, groups) and
  `Revoked API key` (key ID). User names are replaced by an HMAC with a random key per process
  (`maas-api/internal/logger/redaction.go`): the same user has a different hash in another pod or
  after a restart. The key ID links an event to the owner in the key store.
- **Pod logs are short-lived.** On the development cluster the maas-api log reached back about two
  days; events of older keys were gone. `oc logs deploy/maas-api` also reads only one pod.
- **The API server audit log rotates within hours.** On the development cluster the current files
  covered about eight hours. The default audit profile (`Default`) records who changed which object
  and when, without the request body.

The forwarder copies both sources into the LokiStack `usage`, next to the MaaS usage logs, so that
one store holds the evidence for usage and auditability:

| Pipeline | Input | LokiStack tenant |
| --- | --- | --- |
| `maas-api-events` | container `maas-api` in `redhat-ai-gateway-infra` (health probes dropped) | `application` |
| `maas-admin-changes` | Kubernetes and OpenShift API audit events, filtered to writes on MaaS, model, OpenShift AI, identity, RBAC and logging objects; Secrets as metadata only | `audit` |

The audit filter rules are in [clusterlogforwarder.yaml](audit-forwarding/clusterlogforwarder.yaml).
RBAC changes made by service accounts (operator reconciles) are dropped; changes by people and
by GitOps service accounts to the other objects are kept.

The Red Hat OpenShift Logging operator is not needed for MaaS usage logging (that uses the Loki
and OpenTelemetry operators); it is needed only for this forwarder. `stable-6.6` matches the Loki
operator channel.

## Hosted control planes

With hosted control planes, the API servers and their audit logs run on the **management cluster**,
in the hosted control plane namespace. The `api-audit` input on the hosted cluster then collects
nothing; the maas-api pipeline works unchanged. Verified against `openshift/hypershift`, main
(commit `903ad17a`), `control-plane-operator/controllers/hostedcontrolplane/v2/assets/`:

- The `kube-apiserver`, `openshift-apiserver` and `oauth-openshift` pods each have a sidecar
  container `audit-logs` that writes the audit log to stdout. MaaS custom resources are served by
  `kube-apiserver`; OpenShift groups and users by `openshift-apiserver`.
- The management cluster administrators can forward these containers with a ClusterLogForwarder
  on the management cluster (an `application` input with `namespace: <hosted-control-plane-namespace>`
  and the container `audit-logs`), or configure `spec.auditWebhook` on the `HostedCluster` to send
  audit events to a webhook. Until then, the evidence script reads the sidecars directly
  (`--audit-from hcp`); history is limited to the pod logs.
- The audit profile of a hosted cluster is set in the `HostedCluster` on the management cluster,
  `spec.configuration.apiServer.audit.profile`, not in the hosted cluster's `APIServer` resource.

What a hosted control plane environment needs for a complete audit trail:

| Item | Where | Who |
| --- | --- | --- |
| `cluster-logging` operator package (stable-6.6) in the mirror and installed | hosted cluster | platform owners |
| ClusterLogForwarder `maas-audit` (this stage) | hosted cluster | platform owners |
| Forwarding of the `audit-logs` containers of `kube-apiserver` and `openshift-apiserver`, or an audit webhook | management cluster | management cluster administrators |
| Read access to those audit records for the auditors | management cluster or the target store | management cluster administrators |
| Decision on the audit profile (`Default` or `WriteRequestBodies`) | `HostedCluster` | platform owners with the management cluster administrators |

## Audit profile

| Profile | Records | Use |
| --- | --- | --- |
| `Default` | metadata of every request: user, verb, object, time, response code | who changed what and when |
| `WriteRequestBodies` | additionally the request body of create, update and patch | also what was changed; more volume |

OpenShift logs sensitive resources such as Secrets, Routes and OAuth clients at metadata level
only, whatever the profile. With `Default`, the content of a change is reconstructed from Git
(GitOps) or from the configuration snapshot of the evidence script.

## Console view

`lokiStack.namespace` of the UIPlugin: the CRD description says the LokiStack is always looked up
in `openshift-logging`, but the operator uses this field when it is set
(`rhobs/observability-operator`, branch `release-1.5`, commit `e17f613`,
`pkg/controllers/uiplugin/logging.go`, `getLokiStack`). Tested on the development cluster with
Cluster Observability Operator 1.5.6.

## Temporary showcase: live quota counters without authentication

`quota-showcase/` exposes Limitador's counters through a Route **without authentication**, for a
demonstration only. Limitador keeps one counter per user, subscription, model and window
(the token limits of the MaaSSubscriptions), with the remaining budget and the seconds until the
window resets.

Risks and limits:

- Anyone who can reach the router sees the user IDs and their quota use. Use test users, set the
  `ip_whitelist` annotation to the presenter's addresses, and delete the Route afterwards.
- The Route only matches paths under `/counters`. Limitador's endpoints that change counters
  (`POST /check`, `/report`, `/check_and_report`) are outside that path and not forwarded.
- The counters are a snapshot and live in memory: a Limitador restart resets them. A user appears
  only after the first request in the current window. The usage records in the LokiStack remain
  the source for an audit.
- For lasting use, put an authenticating proxy in front instead (for example `kube-rbac-proxy`
  that allows only `GET` for a group of auditors).

HTTP 404 with an empty body comes from Limitador: the namespace is missing (`/counters`,
`/counters/`) or its `/` was sent unencoded. An unknown but well-formed namespace returns 200 with
`[]`. The router does not decode `%2F` (openshift/router, `release-4.22`, haproxy-config.template:
paths are rewritten only with the rewrite-target annotation).

## Observed on the development cluster

State on 18 December 2026:

- The LokiStack `usage`, usage logging and the console view run as described above.
- The Red Hat OpenShift Logging operator was installed on 16 December 2026 from `stable-6.7`
  (`cluster-logging.v6.7.1`, automatic approval) with an OperatorGroup of another name, not from
  `logging-operator/` (`stable-6.6`, manual). Applying `logging-operator/` there would add a
  second OperatorGroup in `openshift-logging`.
- The ClusterLogForwarder `maas-audit` exists and matches `audit-forwarding/` except for one
  extra namespace in the Secret metadata rule.
- The server dry run of `lokistack/base` and `lokistack/custom-ca` against the live LokiStack
  succeeded on 18 December 2026 (the placeholder storage class and the missing CA ConfigMap are
  not checked by the dry run).
