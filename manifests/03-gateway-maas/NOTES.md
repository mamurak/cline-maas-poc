# Stage 03: notes

Design reasoning, sources and development cluster observations for
[the stage README](README.md).

## Gateway

The MaaS gateway is a Gateway API `Gateway`, served by a dedicated Envoy proxy in
`openshift-ingress`, separate from the default OpenShift router. Clients do not reach it through
a Route, unless you choose the `clusterip-route/` alternative. OpenShift AI expects exactly the
name `maas-default-gateway` in `openshift-ingress`.

Why `metallb/` is the recommended choice for clusters without a cloud load balancer:

- It is the standard Gateway API pattern (LoadBalancer Service, listener hostname), the same as
  the development cluster and the upstream default.
- The listener hostname is what MaaS and KServe use to build the model endpoint URLs.
- The gateway gets its own entry point, independent of the router.

Limitations of `clusterip-route/`:

- The upstream MaaS documentation describes this pattern, and the upstream setup script uses it
  for on-premises and disconnected clusters. The same documentation also marks it as not
  compliant with the Gateway API specification and a possible cause of unexpected behaviour.
- Without a listener hostname, endpoint URLs fall back to the Gateway's status address, which
  is the internal Service name. To test: the endpoint shown in the OpenShift AI dashboard and in
  `oc get llminferenceservice -n maas-models` (expected with this variant: an internal name,
  not `maas.example.com`).
- The router's default timeout is 30 seconds; `route.yaml` raises it to 10 minutes. To test:
  long non-streamed requests.

Sources: `red-hat-data-services/models-as-a-service`, branch `rhoai-3.5` (commit `a3e21ea`):
`docs/content/configuration-and-management/gateway-patterns.md`, `scripts/setup-gateway.sh`
(`INGRESS_MODE`), `deployment/base/networking/maas/maas-gateway-api.yaml`,
`maas-controller/pkg/controller/maas/providers_llmisvc.go` (`GetModelEndpoint`). Istio 1.28
`pilot/pkg/config/kube/gateway/deploymentcontroller.go` (ConfigMap keys `deployment`,
`service`). `openshift/metallb`, branch `release-4.22`, `controller/service.go`
(`metallb.io/loadBalancerIPs`).

Service Mesh: the istiod and proxy images come from `registry.redhat.io/openshift-service-mesh/`
by digest, so they must be in the mirror (OpenShift Service Mesh 3 operator package). On the
development cluster the ingress operator is configured with `servicemeshoperator3.v3.3.8` from a
catalog named `redhat-operators`, but no Service Mesh Subscription was created. To test on an
air-gapped cluster whose mirrored catalog has a different name: `oc get gatewayclass
openshift-default` shows `ControllerInstalled=True` ("istiod ... installed").

Route label: the Gateway admits routes only from namespaces labelled
`maas.opendatahub.io/gateway-access: "true"`. The operator sets the label on
`redhat-ai-gateway-infra`, and `04-models/namespace` sets it on the model namespace.

DNS: on AWS, OpenShift created a DNSRecord for the Gateway listener hostname pointing at the
cloud load balancer. Without a cloud load balancer, the Gateway needs MetalLB and a DNS record,
or the passthrough Route variant.

## Connectivity Link

- **Namespace `kuadrant-system`:** the MaaS setup script and documentation default to it, and
  the OpenShift AI operator binds the OpenShift AI administrator group to a role in that
  namespace (`red-hat-data-services/rhods-operator`, branch `rhoai-3.5`, commit `b22a3884`,
  `internal/controller/services/auth/auth_controller_actions.go`).
- **Authorino serving certificate:** the community guide used on the development cluster
  created the Authorino Service with the `service.beta.openshift.io/serving-cert-secret-name`
  annotation before the Kuadrant instance. With Connectivity Link 1.4.4, the Authorino operator
  then took over the Service and removed the annotation, so `authorino-server-cert` was never
  created. Annotating the Service after Kuadrant was `Ready` worked, and the annotation persisted.
  The live Service is owned by the Authorino resource; its managed fields show the annotation
  owned by `kubectl-annotate`.
- **Authorino TLS listener:** the Kuadrant operator creates the Authorino resource. The TLS
  listener was added with `oc patch` and persisted (managed fields: `kubectl-patch`). The MaaS
  controller reports a warning (not a blocker) when no Authorino has `listener.tls.enabled` with
  a `certSecretRef` (`red-hat-data-services/models-as-a-service`, branch `rhoai-3.5`, commit
  `bc2f5786`, `maas-controller/pkg/platform/tenantreconcile/prerequisites.go`,
  `checkAuthorinoTLS`).
- **Authorino CA environment:** `SSL_CERT_FILE` and `REQUESTS_CA_BUNDLE` are set on the
  `authorino` Deployment with `oc set env`, because the Authorino resource has no field for
  environment variables. Source: same repository, `scripts/setup-authorino-tls.sh` and
  `docs/content/configuration-and-management/tls-configuration.md` ("Authorino to maas-api,
  outbound TLS"). The Authorino operator applies the Deployment with server-side apply; the two
  variables belong to another field manager (`kubectl-set`) and persisted after the operator
  reconciled. To test: they survive an operator upgrade.
- **Open point, to test (also stated in the README, step 3c):** on the development cluster the
  `authorino` Deployment mounts no volume at `/etc/ssl/certs/openshift-service-ca/`, the
  directory `SSL_CERT_FILE` points to (volumes and mounts read on 18 December 2026: only
  `tls-cert`), and API key validation works. Check whether the file exists in the container
  (`oc exec -n kuadrant-system deploy/authorino -- ls /etc/ssl/certs/openshift-service-ca/`).
  Expected: the file exists; if not, find out which trust store Authorino uses for its calls to
  `maas-api` before relying on this step.

## MaaS database

- **Two namespaces:** in OpenShift AI 3.5, `maas-api` runs in `redhat-ai-gateway-infra` and
  reads `maas-db-config` there; the MaaS controller treats a missing Secret there as a blocking
  prerequisite (`prerequisites.go`, `checkDatabaseSecret`). The copy in
  `redhat-ods-applications` (the controller namespace) is what older releases used; on upgrade
  the controller copies it to the infra namespace if the infra copy is missing, rewriting the
  host to the fully qualified name (`maas-controller/cmd/manager/main.go`,
  `migrateMaaSDBSecretToInfraNamespace`). The development cluster has both, and this repository
  keeps both.
- **Fully qualified host:** the connection URL must use `postgres.redhat-ods-applications.svc`
  for the PoC database, because `maas-api` runs in another namespace.
- **Upstream order:** database Secret, Gateway, then enable MaaS
  (`docs/content/install/maas-setup.md`). If the Secret is added or changed after MaaS is
  enabled, restart `maas-api`.
- **Infrastructure namespace:** the MaaS controller accepts a pre-created namespace and adds
  the label `opendatahub.io/generated-namespace` that the DSCInitialization NetworkPolicy needs
  (`maas-controller/cmd/manager/main.go`, `ensureManagedNamespaceWithClient`). On the
  development cluster the namespace was created by OpenShift AI and carries
  `app.kubernetes.io/managed-by=ai-gateway-operator`; adoption of a pre-created namespace is to
  test.
- **Option A, existing PostgreSQL:** PostgreSQL 14 or later. `sslmode=require` encrypts the
  connection without verifying the server certificate. `verify-full` needs the database CA in
  the `maas-api` container, which this repository does not configure; to test.
- **Option B, PoC PostgreSQL:** one replica, no TLS (`sslmode=disable`), no backup. Placed in
  `redhat-ods-applications` as on the development cluster. The upstream documentation places a
  built-in PostgreSQL in the infra namespace instead; not tested here. The image is the
  `rhel9/postgresql-16` digest from the `relatedImages` of `rhods-operator.3.5.2`
  (`sha256:927a2003...`), so oc-mirror mirrors it with the operator. The development cluster
  runs another digest of the same image (`sha256:18c881e2...`, in
  `reference/dev-cluster/maas/postgres.yaml`).
- **NetworkPolicy:** the operator's NetworkPolicies in `redhat-ods-applications` admit traffic
  from namespaces labelled `opendatahub.io/generated-namespace=true`, which is how `maas-api`
  reaches the PoC database. Other consumers need their own NetworkPolicy (the stage 08 history in
  `reference/dev-cluster/benchmarks/` shows one).

## MaaS telemetry

Enabled on the development cluster on 10 December 2026 (`MaasTenantConfig default-tenant`,
`spec.telemetry.enabled: true`). The CRD shows `true` as default, but with `telemetry` unset the
controller treats it as off. Source: `red-hat-data-services/models-as-a-service`, branch
`rhoai-3.5`, `maas-controller/pkg/platform/tenantreconcile/postrender.go`
(`isTelemetryEnabled`). The controller then created the Kuadrant TelemetryPolicy
`maas-telemetry` and the Istio Telemetry `latency-per-subscription` in `openshift-ingress`.

The AITenant controller creates `default-tenant` and only sets its metadata on later
reconciles, so the patched `spec.telemetry` persists
(`maas-controller/pkg/controller/maas/aitenant_controller.go`).

Result on the development cluster:

- The Limitador metrics `authorized_calls` and `authorized_hits` (tokens) carry the labels
  `subscription`, `model`, `organization_id` and `cost_center` for requests made after telemetry
  was enabled. Older counts stay in a series without these labels. The MaaS usage dashboard
  (`dashboard-3-maas-usage-admin`) reads these metrics from the OpenShift AI Thanos querier.
- A streamed request with `stream_options.include_usage` returns the token usage in its final
  chunk.
- Per-user metrics: `captureUser: true` was set later the same day. The Limitador metrics then
  also carry a `user` label. The CRD defaults it to `false` and warns about data protection
  implications (`api/maas/v1alpha1/tenant_types.go`). The patch in this repository sets `false`;
  decide per environment.
- To test: the Istio request duration metric shows `subscription="unknown"` for all requests,
  although the gateway AuthPolicy injects `X-MaaS-Subscription`. Expected: the subscription
  name.

## Observed on the development cluster

Checked on 16 December 2026 (OpenShift 4.22.24 on AWS). The development cluster runs the
equivalent of `gateway/base/`, created on 10 December by following Phases 2 to 4 of the community
guide [rhoai-maas-guide](https://github.com/rh-aiservices-bu/rhoai-maas-guide) (commit
`d2e6c3b`), with the deviations described above (annotation after `Ready`, CA environment,
Secret in two namespaces). Phase 1 was skipped because its Subscriptions use the unpinned
channels `stable` (Connectivity Link) and `stable-3.x` (OpenShift AI); the guide's
DataScienceCluster and GPU HardwareProfile were not used either.

- The Gateway is `Programmed`, with the conditions `LoadBalancerReady` and `DNSReady`. Its
  Service `maas-default-gateway-openshift-default` has type `LoadBalancer` with an AWS load
  balancer, separate from the load balancer of the default router. There is no Route for the
  gateway.
- The ingress operator created a DNSRecord (CNAME) for the listener hostname to that load
  balancer, because it manages the cluster's DNS zone on AWS.
- The listener uses the cluster's wildcard ingress certificate, issued by a public CA through
  cert-manager, so clients trust it without extra configuration. `/maas-api/health` returned
  200 (`{"status":"healthy"}`) with certificate verification, `/v1/models` without a key 401.
  `ModelsAsAServiceReady=True`.
- The GatewayClass reports istiod v1.28.10 installed by the ingress operator. No Service Mesh
  Subscription or CSV exists on the cluster.
- The operator's own `data-science-gateway` (dashboard) uses the `clusterip-route/` pattern:
  a ClusterIP Service behind a reencrypt Route without `destinationCACertificate`.
- Differences from `gateway/base/`: the development Gateway also has a plain HTTP listener on
  port 80, its hostname is under the apps domain, and it uses the wildcard ingress certificate.
- The MaaS API key cleanup CronJob in `redhat-ai-gateway-infra` failed its first run, which
  started before `maas-api` was ready. The next scheduled run succeeded. No action is needed.

`gateway/metallb/` and `gateway/clusterip-route/` were only checked with `oc kustomize` and a
server-side dry run (the development cluster has no MetalLB). `connectivity-link/`,
`maas-db/` and the patches were checked with a server-side dry run on 18 December 2026; the PoC
PVC dry run fails on the development cluster only because the existing PVC has another storage
class (immutable), and passes in an empty namespace.

## Authorization under load

Every model request passes an Authorino check before it reaches the model. Connectivity Link
configures the gateway's wasm module with a 200 ms deadline for that check and
`failureMode: deny`: a check that takes longer fails the request with HTTP 500 and a short
body, without reaching the model. Rate limit checks use 100 ms with `failureMode: allow`.
See the `kuadrant-maas-default-gateway` EnvoyFilter in `openshift-ingress` (read-only):

```bash
oc get envoyfilter -n openshift-ingress kuadrant-maas-default-gateway -o yaml \
  | grep -o '"auth-service":{[^}]*}'
```

Observed on the development cluster during the stage 07 benchmarks (one Authorino replica,
no resource requests, default log level):

- When 16 or 32 long requests started at the same moment, some checks missed the deadline
  and those requests failed with 500. Spreading the start of the requests over 10 seconds
  avoided it.
- A client that retries at once turns a few failures into a storm: a failed request returns
  in about 200 ms, the client sends the next one, and Authorino ran at about 12 CPU cores
  while almost every request failed. maas-api (API key validation) and PostgreSQL stayed fast.

For the target cluster, to test before the load tests:

- More Authorino replicas (`spec.replicas` of the Authorino resource in `kuadrant-system`;
  check whether the Kuadrant operator keeps the change) and a lower log level (`spec.logLevel`).
  Expected result: no HTTP 500 at 32 simultaneous requests.
- Whether the 200 ms deadline can be changed in this Connectivity Link release.
- Watch for HTTP 500 with upstream host `-` in the gateway access log, and for
  `gRPC status code is not OK` from `kuadrant_wasm_shim` in the gateway proxy log.
