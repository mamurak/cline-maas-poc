# Scripts

Read-only tools for platform owners. Everything that talks to the cluster uses read-only `oc`
commands, plus read-only API queries with the caller's own token where the script header names
them.

| Path | What it does | Status |
| --- | --- | --- |
| [`prereq-check.sh`](prereq-check.sh) | Checks the prerequisites of the stages: PASS, WARN or FAIL per check, with a summary | tested on the development cluster |
| [`audit-evidence.py`](audit-evidence.py) | Exports the API key trail, key events, usage per user and admin changes | tested on the development cluster |
| [`benchmarks/`](benchmarks/) | Report for the Eval Hub GuideLLM jobs | tested on the development cluster |
| [`showback/`](showback/) | Usage export and example showback | drafted, export tested on the development cluster |

## Prerequisite check

```bash
oc login ...                                  # as the account that applies the stages
scripts/prereq-check.sh                       # all checks
scripts/prereq-check.sh --skip operators      # before stage 00: operators not installed yet
scripts/prereq-check.sh --only gpu,storage    # selected checks
scripts/prereq-check.sh --list                # check ids
```

It needs `oc` and Bash 4 or later, nothing else. It reads no Secrets, makes no HTTP requests of
its own and changes nothing. Exit code 0 means no FAIL, 1 at least one FAIL, 2 that the cluster
was not reachable or an argument was wrong. API timeouts are retried (`RETRIES`, default 3).

### Checks

| Id | Checks | FAIL when | WARN when |
| --- | --- | --- | --- |
| `version` | ClusterVersion | not 4.22 | last update not `Completed` |
| `nodes` | node conditions | | a node is not Ready |
| `gpu` | nodes labelled `nvidia.com/gpu.present=true`: `nvidia.com/gpu.product`, allocatable `nvidia.com/gpu`, taint, NVIDIA ClusterPolicy | no GPU node, or a GPU node without allocatable GPUs | product not in `GPU_PRODUCTS`, missing label or taint, ClusterPolicy not ready |
| `operators` | CSVs by name prefix and phase; versions pinned in stage 00; InstallPlans waiting for approval (INFO) | a required operator missing or not `Succeeded` | version differs from the pin, optional operator not `Succeeded` |
| `servicemesh2` | CSV `servicemeshoperator.*`, CRD `servicemeshcontrolplanes.maistra.io` | Service Mesh 2 installed | the CRD is left over |
| `gatewayapi` | Gateway API CRDs; the Service Mesh 3 catalog that the ingress operator names; GatewayClass `openshift-default` | a CRD missing | that catalog is missing or not READY; the GatewayClass controller is not installed |
| `uwm` | `cluster-monitoring-config` and the user workload Prometheus | `enableUserWorkload: true` not set | Prometheus not running |
| `mirror` | ImageDigestMirrorSets and the registries they cover | none on an air-gapped cluster (`AIRGAPPED=true`) | none on a connected cluster or with hosted control planes; `registry.redhat.io` or `nvcr.io` not covered |
| `catalogs` | catalog sources; package, channel and version of every package in `mirror/imageset-config.yaml` | no READY catalog; a required package version missing | a catalog not READY |
| `storage` | default storage class, or `STORAGE_CLASS` | `STORAGE_CLASS` not found | no default class; provisioner looks like file or object storage |
| `rhoai` | DSCInitialization, DataScienceCluster (`ModelsAsAServiceReady`), `maas-default-gateway`, MaaSModelRefs | (informational only) | |
| `devspaces` | CheCluster and the CA bundle ConfigMaps merged into workspaces | (informational only) | |
| `permissions` | `oc auth can-i` for what the stages create | the caller cannot list nodes or CSVs (results incomplete) | a permission a stage needs is missing |

### Settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `SKIP_CHECKS`, `ONLY_CHECKS` | empty | comma-separated check ids, same as `--skip` and `--only` |
| `EXPECTED_OCP` | `4.22` | expected OpenShift minor version |
| `GPU_PRODUCTS` | `NVIDIA-H200,NVIDIA-L40S` | GPU products that the stage 04 manifests select |
| `AIRGAPPED` | `true` | `false` turns a missing ImageDigestMirrorSet into a WARN |
| `CATALOG_SOURCE` | any catalog | catalog source for Red Hat packages, for example `cs-redhat-operator-index-v4-22` from oc-mirror |
| `CERTIFIED_CATALOG_SOURCE` | any catalog | catalog source for the NVIDIA GPU Operator, for example `cs-certified-operator-index-v4-22` |
| `STORAGE_CLASS` | default class | storage class for the LokiStack and PostgreSQL |
| `MODEL_NAMESPACE` | `maas-models` | model namespace |
| `OC`, `REQUEST_TIMEOUT`, `RETRIES` | `oc`, `30s`, `3` | client binary, per-request timeout, retries on API timeouts |

The pinned versions are at the top of the script (`OPERATORS`, `PACKAGES`). Keep them in sync with
stage 00 and `mirror/imageset-config.yaml`.

Not checked, because it needs more than read-only `oc`: that the nodes can pull from the mirror,
the LDAP directory, DNS and TLS for the gateway hostname, the load balancer address, PostgreSQL
and S3 endpoints. The stage READMEs describe how to test them.

### Development cluster result

On the connected development cluster (18 December 2026, `AIRGAPPED=false`): 57 PASS, 2 WARN,
0 FAIL. The two warnings were expected there: no ImageDigestMirrorSet (connected cluster) and
the OpenShift Logging operator at 6.7.1 instead of the pinned 6.6.3.
