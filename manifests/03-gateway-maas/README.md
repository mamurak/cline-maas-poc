# Stage 03: gateway and MaaS platform

The MaaS gateway is the single HTTPS entry point for clients: the OpenAI-compatible API
(`https://maas.example.com/v1/...`) and the MaaS API for API keys
(`https://maas.example.com/maas-api/...`). This stage creates the Gateway, Red Hat Connectivity
Link (Kuadrant, Authorino with TLS), the PostgreSQL API key store and the MaaS telemetry
setting, in the order MaaS needs them.

Status: `gateway/base/` runs on the development cluster; `gateway/metallb/` and
`gateway/clusterip-route/` drafted, to test. `connectivity-link/`, `maas-db/` and
`maas-telemetry/` drafted from the development cluster configuration, server dry run on the
development cluster.

## Directories

| Directory | Content | Status |
| --- | --- | --- |
| `gateway/base/` | GatewayClass, Gateway `maas-default-gateway` with a LoadBalancer Service, proxy resources, TLS Secret template | runs on the development cluster |
| `gateway/metallb/` | `base/` plus a fixed MetalLB address for the gateway Service | drafted, to test |
| `gateway/clusterip-route/` | `base/` with a ClusterIP Service behind a reencrypt Route on the default router | drafted, to test |
| `connectivity-link/` | Namespace `kuadrant-system`, Kuadrant instance; `authorino-tls-patch.yaml` for the post-Ready step | dry run; equivalent runs on the development cluster |
| `maas-db/infra-namespace/` | Namespace `redhat-ai-gateway-infra`, so that the database Secret exists before MaaS starts | dry run |
| `maas-db/postgres-poc/` | Option B: PoC PostgreSQL 16 (PVC, Service, Deployment) and `postgres-creds` template | dry run of Service and Deployment (the PVC differs from the development cluster's PVC in its immutable storage class); equivalent runs on the development cluster |
| `maas-db/maas-db-config-secret-template.yaml` | Secret `maas-db-config` for both namespaces (options A and B) | template |
| `maas-telemetry/` | Merge patch for `MaasTenantConfig default-tenant`: telemetry on, `captureUser` decision | dry run |

Choose the gateway variant:

```text
 base/, metallb/:    client --HTTPS--> gateway address (load balancer) --> Envoy --> maas-api, models
 clusterip-route/:   client --HTTPS--> router --reencrypt--> gateway Service (ClusterIP) --> Envoy --> ...
```

| | `base/` | `metallb/` (recommended without a cloud load balancer) | `clusterip-route/` |
| --- | --- | --- | --- |
| Entry point | Load balancer address from the platform | Dedicated address from a MetalLB pool | The default router |
| Needs | A platform that provides LoadBalancer Services | MetalLB Operator and instance, one free address on the node network | Nothing extra |
| DNS | Record for the hostname to the load balancer (created automatically only where OpenShift manages DNS) | A record for the hostname to the MetalLB address | Hostname under the apps wildcard, or a record to the router |
| Client certificate | `maas-gateway-tls` on the Gateway | `maas-gateway-tls` on the Gateway | The router's certificate |
| Listener hostname | Set | Set | None |

Check whether the platform already provides load balancer addresses (read-only):

```bash
oc get svc -A --field-selector spec.type=LoadBalancer \
  -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,EXTERNAL:.status.loadBalancer.ingress
oc get csv -n metallb-system 2>/dev/null
```

Services with an external address mean `base/` is enough. Pending addresses and no MetalLB mean
`metallb/` (after installing MetalLB) or `clusterip-route/`. Reasons and limitations: `NOTES.md`.

## Prerequisites

- Stage 00: Connectivity Link CSV `Succeeded` (with Authorino, Limitador and DNS operators);
  MetalLB Operator and a `MetalLB` instance in `metallb-system` for `metallb/`.
- Stage 01: DSCInitialization applied (the namespace `redhat-ods-applications` exists). The
  DataScienceCluster is applied in the middle of this stage (Apply, step 6).
- OpenShift 4.22 with Gateway API. Creating the GatewayClass makes the ingress operator install
  istiod; its images come from the OpenShift Service Mesh 3 package, which must be in the mirror.
  Service Mesh 2 is not installed.
- A TLS certificate for the hostname, issued by a CA the clients trust (`base/`, `metallb/`). The
  Dev Spaces workspaces must trust that CA.
- For `metallb/`: one free address on the node network that the clients can reach. On hosted
  control planes, MetalLB runs in the hosted cluster and the address must be on the network of
  its worker nodes.
- A DNS record for the hostname (see the table above).
- For option A: a PostgreSQL 14 or later database and user for MaaS, reachable from the cluster.
  For option B: a block storage class.

## Placeholders

| Placeholder | File | Meaning |
| --- | --- | --- |
| `maas.example.com` | `gateway/base/gateway.yaml`, `gateway/clusterip-route/route.yaml`, TLS template | Client-facing MaaS hostname |
| `192.0.2.10` | `gateway/metallb/*` | MetalLB address of the gateway |
| `<PEM certificate ...>`, `<PEM private key>` | `gateway/base/tls-secret-template.yaml` | Gateway certificate chain and key |
| `<db-user>`, `<db-password>`, `<db-host>`, `<db-name>` | `maas-db/maas-db-config-secret-template.yaml` | PostgreSQL connection (option A); with option B `<db-host>` is `postgres.redhat-ods-applications.svc` |
| `sslmode=require` | `maas-db/maas-db-config-secret-template.yaml` | TLS mode of the database connection (`disable` for option B) |
| `<db-password>`, `maas` (user, database) | `maas-db/postgres-poc/postgres-creds-secret-template.yaml` | PoC PostgreSQL credentials |
| `block-storage` | `maas-db/postgres-poc/pvc.yaml` | Block storage class of the PoC PostgreSQL volume |
| `captureUser: false` | `maas-telemetry/telemetry-patch.yaml` | Whether metrics carry the user ID (data protection decision) |

## Apply

Manual, in this order:

1. Gateway TLS Secret (`base/`, `metallb/`), then the Gateway variant:

   ```bash
   oc create secret tls maas-gateway-tls -n openshift-ingress \
     --cert=maas.example.com.fullchain.pem --key=maas.example.com.key
   oc kustomize manifests/03-gateway-maas/gateway/metallb    # review (or base, clusterip-route)
   oc apply -k manifests/03-gateway-maas/gateway/metallb
   ```

2. Connectivity Link, and wait until Kuadrant is `Ready`:

   ```bash
   oc apply -k manifests/03-gateway-maas/connectivity-link
   oc wait kuadrant kuadrant -n kuadrant-system --for=condition=Ready --timeout=10m
   ```

3. Post-Ready steps on operator-created objects (manual, also with GitOps). Only after step 2:
   the Authorino operator removes the annotation from a Service that existed before.

   ```bash
   # a) Serving certificate for Authorino's listener
   oc annotate service authorino-authorino-authorization -n kuadrant-system \
     service.beta.openshift.io/serving-cert-secret-name=authorino-server-cert --overwrite
   oc get secret authorino-server-cert -n kuadrant-system      # check: type kubernetes.io/tls

   # b) TLS listener on the Authorino resource
   oc patch authorino authorino -n kuadrant-system --type merge \
     --patch-file manifests/03-gateway-maas/connectivity-link/authorino-tls-patch.yaml
   oc get authorino authorino -n kuadrant-system -o jsonpath='{.spec.listener.tls}{"\n"}'
   # check: {"certSecretRef":{"name":"authorino-server-cert"},"enabled":true}

   # c) CA trust for Authorino's calls to maas-api, as the upstream MaaS setup script does
   #    (the Authorino resource has no env field). Unverified, see the note below.
   oc set env deployment/authorino -n kuadrant-system \
     SSL_CERT_FILE=/etc/ssl/certs/openshift-service-ca/service-ca-bundle.crt \
     REQUESTS_CA_BUNDLE=/etc/ssl/certs/openshift-service-ca/service-ca-bundle.crt
   oc rollout status deployment/authorino -n kuadrant-system
   oc set env deployment/authorino -n kuadrant-system --list | grep -E 'SSL_CERT_FILE|REQUESTS_CA_BUNDLE'
   ```

   **Step c is unverified (to test).** The upstream MaaS setup script sets both variables, but
   the `authorino` Deployment mounts no volume at `/etc/ssl/certs/openshift-service-ca/`: on the
   development cluster it mounts only `tls-cert`, so the file the variables point to may not
   exist, and API key validation works there all the same. Check in the container (this runs a
   command in the pod, so it is not a read-only check):
   `oc exec -n kuadrant-system deploy/authorino -- ls -l /etc/ssl/certs/openshift-service-ca/`.
   Expected: `service-ca-bundle.crt` exists. If it does not, step c has no effect: Authorino
   uses its default trust store for the calls to `maas-api`. Apply step c anyway to match the
   upstream procedure, and rely on the end-to-end check instead: after stages 04 and 05, a
   request with an API key returns HTTP 200 (stage 05, Verify). Authorino calls `maas-api` to
   validate every API key, so a TLS trust problem shows up there as HTTP 401 or 500.

   What survives: on the development cluster the annotation, the TLS listener and both
   variables persisted through operator reconciles for more than a week. If the Kuadrant
   instance is deleted and recreated, the Service, Authorino resource and Deployment are
   recreated: repeat a) to c). To test: all three survive a Connectivity Link upgrade (expected:
   the checks above still pass; otherwise repeat a) to c)). Re-run the checks after every
   Connectivity Link upgrade.

4. Database, option A (existing PostgreSQL 14 or later): create the database and user, then
   go to step 5. Option B (PoC PostgreSQL):

   ```bash
   oc create secret generic postgres-creds -n redhat-ods-applications \
     --from-literal=POSTGRES_USER=maas --from-literal=POSTGRES_PASSWORD='<db-password>' \
     --from-literal=POSTGRES_DB=maas
   oc apply -k manifests/03-gateway-maas/maas-db/postgres-poc
   oc rollout status deployment/postgres -n redhat-ods-applications
   ```

5. Infrastructure namespace and the Secret `maas-db-config` in both namespaces, with the fully
   qualified database host (see the template):

   ```bash
   oc apply -k manifests/03-gateway-maas/maas-db/infra-namespace
   for ns in redhat-ai-gateway-infra redhat-ods-applications; do
     oc create secret generic maas-db-config -n "$ns" \
       --from-literal=DB_CONNECTION_URL='postgresql://<db-user>:<db-password>@<db-host>:5432/<db-name>?sslmode=require'
   done
   ```

6. Stage 01: apply `datasciencecluster/` (MaaS `Managed`) and `dashboard/`.

7. Wait for MaaS (see Verify: `ModelsAsAServiceReady`, `/maas-api/health`, `/v1/models`).

8. MaaS telemetry (manual patch on the operator-created `MaasTenantConfig`). Decide
   `captureUser` first (see the comment in the patch file):

   ```bash
   oc patch maastenantconfig default-tenant -n models-as-a-service --type merge \
     --patch-file manifests/03-gateway-maas/maas-telemetry/telemetry-patch.yaml
   oc get telemetrypolicy maas-telemetry -n openshift-ingress
   oc get telemetry.telemetry.istio.io latency-per-subscription -n openshift-ingress
   ```

If a Secret is changed after `maas-api` runs, restart it:
`oc rollout restart deployment/maas-api -n redhat-ai-gateway-infra`.

GitOps (Argo CD), as separate Applications in this order:

1. `03-gateway`: path `gateway/<variant>`. The TLS Secret stays manual or comes from your secret
   management (or a cert-manager Certificate).
2. `03-connectivity-link`: path `connectivity-link/`. Then step 3 by hand. Argo CD does not
   manage the Service, the Authorino resource or the Deployment, so it does not revert the
   changes.
3. `03-maas-db`: paths `maas-db/infra-namespace/` and, for option B, `maas-db/postgres-poc/`. The
   Secrets `postgres-creds` and `maas-db-config` stay manual or come from your secret management.
4. Stage 01 `01-dsc`.
5. Step 8 by hand.

## Verify

Gateway (read-only):

```bash
oc get gatewayclass openshift-default
oc get gateway maas-default-gateway -n openshift-ingress
oc get svc maas-default-gateway-openshift-default -n openshift-ingress
oc get pods -n openshift-ingress -l gateway.networking.k8s.io/gateway-name=maas-default-gateway
oc get dnsrecord -n openshift-ingress     # only where OpenShift manages DNS
oc get route maas-gateway -n openshift-ingress   # clusterip-route/ only
```

Expected: the GatewayClass is `Accepted` with `ControllerInstalled=True`; the Gateway is
`Programmed` with an address (the load balancer address for `base/` and `metallb/`, for example
`192.0.2.10`; the internal Service name for `clusterip-route/`); the Service has type
`LoadBalancer` with that external address, or `ClusterIP` for `clusterip-route/`; two proxy pods
run.

Connectivity Link and MaaS:

```bash
oc get kuadrant kuadrant -n kuadrant-system -o jsonpath='{range .status.conditions[*]}{.type}={.status}{"\n"}{end}'
oc get pods -n kuadrant-system
oc get dsc default-dsc -o jsonpath='{range .status.conditions[?(@.type=="ModelsAsAServiceReady")]}{.status} {.message}{"\n"}{end}'
oc get pods -n redhat-ai-gateway-infra
oc get maastenantconfig default-tenant -n models-as-a-service -o jsonpath='{.spec.telemetry}{"\n"}'
```

Expected: Kuadrant `Ready=True`; Authorino, Limitador and the operators run; the DataScienceCluster
reports `ModelsAsAServiceReady` `True`; `maas-api` runs in `redhat-ai-gateway-infra`; telemetry
shows `"enabled":true`.

From a client (no API key needed):

```bash
curl -s https://maas.example.com/maas-api/health                         # {"status":"healthy"}
curl -s -o /dev/null -w '%{http_code}\n' https://maas.example.com/v1/models   # 401
```

If DNS is not ready yet, test against the address directly without changing DNS:
`curl --resolve maas.example.com:443:192.0.2.10 https://maas.example.com/maas-api/health`.

## Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| GatewayClass without `ControllerInstalled=True` | Service Mesh 3 images not in the mirror, or Service Mesh 2 installed | Mirror the `servicemeshoperator3` package; remove Service Mesh 2 |
| Gateway not `Programmed`, Service address pending | No load balancer on the platform | Use `metallb/` or `clusterip-route/` |
| `authorino-server-cert` does not appear | Annotation set before Kuadrant was `Ready` and removed by the operator | Repeat step 3 a) now that Kuadrant is `Ready` |
| Authorino pod fails to start, missing Secret | TLS patch applied before the Secret existed | Check step 3 a); the pod starts once the Secret exists |
| `ModelsAsAServiceReady=False`, "gateway openshift-ingress/maas-default-gateway not found" | Gateway missing or in another namespace | Apply `gateway/<variant>`; the name and namespace are fixed |
| `ModelsAsAServiceReady=False`, "database Secret 'maas-db-config' not found in namespace 'redhat-ai-gateway-infra'" | Secret missing in the infra namespace | Step 5 |
| `maas-api` crash-loops with connection errors | Short host name, wrong `sslmode`, unencoded special characters, or database not reachable | Use the fully qualified host; check the URL; restart `maas-api` after fixing the Secret |
| API key requests fail with HTTP 401 or 500 although the key is valid | Authorino cannot call `maas-api` over TLS | Check step 3 b) and c); `oc logs deploy/authorino -n kuadrant-system` |
| HTTP 500 with a short body under load, upstream host `-` in the gateway access log | Authorino check exceeded its 200 ms deadline | See "Authorization under load" in `NOTES.md` |
| No `maas-telemetry` TelemetryPolicy after step 8 | `enabled` not set, or patch on the wrong object | Check `oc get maastenantconfig -A` and the patch output |

Design notes, sources and development cluster observations: [`NOTES.md`](NOTES.md).
