# Stage manifests applied on the development cluster

Which kustomizations in [`manifests/`](../../manifests/) are applied on the development cluster,
and whether the live objects match the manifests. State on **16 December 2026** (stage 09 updated in the evening, after it was deployed); stages
00, 01, 02, 03 and 06 checked again on **18 December 2026**.

How it was checked, with read-only commands and server-side dry runs (nothing changed):

1. Render each kustomization with `oc kustomize` and look up every object with `oc get`.
2. Compare each existing object with the manifest: `oc diff -f -`, and the
   `kubectl.kubernetes.io/last-applied-configuration` annotation where present.

Legend: **applied** = all objects exist and match the manifest, apart from the noted
placeholders or fields that an operator fills in. **partly** = some objects exist or they differ
from the manifest. **not applied** = none of the objects of the kustomization exist.

## Summary

| Kustomization | Status | Notes |
| --- | --- | --- |
| `00-operators/required`, `devspaces`, `tempo` | partly | All operators installed with the same packages. Only OpenShift AI, Connectivity Link, OpenTelemetry, Loki and Tempo use manual approval with the pinned CSV; the others use automatic approval (NFD, cert-manager, Dev Spaces without the stage's `startingCSV` or with an older one). The Subscriptions were created before the stage existed, from the configuration in [`operators/`](operators/). |
| `00-operators/metallb` | not applied | MetalLB is not installed. |
| `00-operators/gpu-instances` | partly | Same ClusterPolicy. The live NFD instance holds the operator's full sample configuration; the stage keeps only its active lines (same effect). |
| `01-rhoai/user-workload-monitoring` | applied | |
| `01-rhoai/dsci`, `01-rhoai/tracing` | applied | The live DSCInitialization matches `tracing/` (metrics and traces). |
| `01-rhoai/datasciencecluster` | partly | Live: `workbenches`, `mlflowoperator` and `ogx` `Managed` (community guide defaults); the stage sets them to `Removed`. |
| `01-rhoai/dashboard` | applied | The live object also has `vLLMDeploymentOnMaaS: true`, set in the dashboard. |
| `02-identity/ldap`, `02-identity/group-sync` | not applied | No directory on the development cluster (htpasswd and Keycloak stand-ins, see [`identity/`](identity/)). |
| `02-identity/auth` | applied | Last-applied configuration identical to the manifest. |
| `03-gateway-maas/gateway/base` | partly | Created on 10 December from the configuration in [`maas/gateway.yaml`](maas/gateway.yaml), before stage 03 existed. Differences: see below. |
| `03-gateway-maas/gateway/clusterip-route` | not applied | The cluster gets a load balancer address on AWS, so the Route alternative is not needed. |
| `03-gateway-maas/gateway/metallb` | not applied | MetalLB is not installed (no `IPAddressPool` API). |
| `03-gateway-maas/connectivity-link` | applied | Created from [`maas/kuadrant.yaml`](maas/kuadrant.yaml) before the stage existed. The post-Ready steps (Service annotation, Authorino TLS listener, `authorino` environment) are in place. |
| `03-gateway-maas/maas-db/infra-namespace` | applied | Namespace created by OpenShift AI, not by the stage. |
| `03-gateway-maas/maas-db/postgres-poc` | partly | Created from [`maas/postgres.yaml`](maas/postgres.yaml): storage class `gp3-csi` instead of the placeholder, and another digest of the same `rhel9/postgresql-16` image. Both `maas-db-config` Secrets exist. |
| `03-gateway-maas/maas-telemetry` | partly | Telemetry enabled; live `captureUser: true`, the patch sets `false`. |
| `04-models/namespace` | applied | |
| `04-models/l40s/gemma-4-31b` | applied | Then overlaid by `07-llmd-scaling/l40s/random`, which adds the scheduler configuration reference. |
| `04-models/l40s/gpt-oss-120b` | not applied | The single 4x L40S node runs Gemma (2 replicas with 2 GPUs each). |
| `04-models/h200` | not applied | No H200 GPUs on the development cluster. |
| `05-subscriptions/l40s` | applied | Last-applied configuration identical to the manifest. The MaaS controller removes the empty `users: []` lists from the live objects. |
| `05-subscriptions/h200` | not applied | Same object names as `l40s`; the H200 models do not exist. |
| `06-usage-logging/lokistack/base` | partly | Created from [`monitoring/usage-logging.yaml`](monitoring/usage-logging.yaml): storage class `gp3-csi` instead of the placeholder, and `spec.storage.tls.caName: openshift-service-ca.crt` for the in-cluster ODF S3 endpoint. |
| `06-usage-logging/usage-logging` | applied | `Config default` has `usageLogging: true`. |
| `06-usage-logging/logging-operator` | partly | Installed on 16 December from `stable-6.7` (`cluster-logging.v6.7.1`, automatic approval) with an OperatorGroup of another name. Applying the directory would add a second OperatorGroup. |
| `06-usage-logging/audit-forwarding` | applied | The live forwarder lists one extra namespace in the Secret metadata rule. |
| `06-usage-logging/audit-forwarding-siem` | not applied | |
| `06-usage-logging/logging-console` | applied | |
| `06-usage-logging/quota-showcase` | not applied | Temporary; checked with a server dry run only. |
| `07-llmd-scaling/l40s/scheduler-configs` | applied | ConfigMap `gemma-4-31b-l40s-scheduler` with both configurations. |
| `07-llmd-scaling/l40s/random` | applied | The active configuration: the model uses the key `random`. |
| `07-llmd-scaling/l40s/intelligent` | not active | Differs from the live model only in the scheduler key (`intelligent` instead of `random`). It may have been applied before the switch back; the cluster does not show that. |
| `08-evalhub/namespace` | applied | |
| `08-evalhub/evalhub` | applied | Last-applied configuration identical to the manifest. The operator adds three default `collections` to the live object. |
| `08-evalhub/tokenizer` | applied | Job `copy-tokenizer-gemma-4-31b` completed. |
| `08-evalhub/guidellm-job/base` | partly | ConfigMap `trusted-ca` and PVC `benchmark-results` exist. The Job `guidellm-shared-prefix` does not. A benchmark Job with the same command ran under another name (`gl-random-shared-prefix`). |
| `08-evalhub/guidellm-job/no-prefix` | partly | Shares the ConfigMap and PVC with `base`; the Job `guidellm-no-prefix` does not exist. |
| `09-guardrails/guarded-model/l40s` (topic only) | applied | With the cluster's apps domain in place of `apps.example.com`. Credential Secret created from the template with the `maas-gateway-caller` token. |
| `09-guardrails/maas-access/l40s` (topic only) | applied | The MaaS controller removes the empty `users: []` lists. The group `guardrails-service` does not exist: the MaaS key in `maas-api-key` belongs to another account and subscription. |
| `09-guardrails/topic-moderation/l40s` | applied | `config.yaml` with the cluster's MaaS hostname and `http://` in `base_url` (the dev Gateway's extra HTTP listener). Service and Route were deleted once so that the operator recreated them with auth. Test results in the [stage notes](../../manifests/09-guardrails/NOTES.md). |
| `09-guardrails/guarded-model/l40s-harm`, `maas-access/l40s-harm`, `harm-moderation/l40s`, `granite-model/l40s` | not applied | The harm moderation path. |
| `09-guardrails/*/h200` | not applied | No H200 GPUs. |

## Differences in detail

### Stage 03 gateway

The live Gateway `maas-default-gateway` and ConfigMap `maas-gateway-options` correspond to
`gateway/base` with a LoadBalancer Service. They differ from the manifests in:

- **Hostname:** the development cluster's MaaS hostname instead of `maas.example.com` (placeholder,
  expected).
- **TLS Secret:** `cert-manager-ingress-cert` instead of `maas-gateway-tls`.
- **An extra plain-HTTP listener** `http` on port 80 for the same hostname. Stage 03 has only the
  HTTPS listener.
- **ConfigMap comment:** the explanation of the 500m CPU request is worded differently. The values
  are the same.

Before re-applying stage 03 here, decide whether to keep the HTTP listener: re-applying removes it.

### Stage 04 and stage 07

`04-models/l40s/gemma-4-31b` and `07-llmd-scaling/l40s/random` manage the same
LLMInferenceService. The last apply came from stage 07, so the live object matches `random` and
shows a difference against stage 04 (`router.scheduler.config.ref`). Applying stage 04 again
would remove the scheduler configuration reference.

## Not covered

- Objects of this cluster that no stage covers: the development identity (Keycloak, htpasswd,
  groups by hand), OpenShift Data Foundation and its ObjectBucketClaims and the OpenShift GitOps
  operator. The CheCluster predates `clients/cline/devspaces/checluster/` and has the same
  defaults as its `base/`. See the mapping in the [README](README.md) of this directory.
- Fixtures under [`dev/`](../../dev/), which are not stage manifests.
- Jobs that Eval Hub creates for evaluation runs.
