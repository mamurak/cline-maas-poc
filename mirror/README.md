# Mirroring for an air-gapped cluster

[`imageset-config.yaml`](imageset-config.yaml) is an oc-mirror v2 `ImageSetConfiguration` with
everything this repository needs in the mirror registry: the operator packages of stage 00 with
their dependencies, and every image a stage manifest references by digest. Run it before stage
00, and again whenever a pinned version or a digest in `manifests/` changes.

The cluster already exists, so the OpenShift release is not mirrored. A commented example is at
the top of `mirror:`.

Status: **drafted**. The file parses and uses only fields of the oc-mirror v2 API (checked against
`openshift/oc-mirror`, branch `release-4.22`). Package names, channels and versions were checked
against the OpenShift 4.22 catalogs on the development cluster. A full oc-mirror run is **to
test**: it needs registry credentials and a mirror registry, and the development cluster is
connected.

## What oc-mirror does and does not do

- **Operators:** it builds a filtered copy of each catalog with only the listed packages and
  versions, and mirrors the images of those bundles (`relatedImages`).
- **No dependency resolution.** oc-mirror v2 filters the catalog and does not add the packages a
  bundle depends on. Every dependency is listed explicitly: Authorino, Limitador and DNS for
  Connectivity Link, the DevWorkspace operator for Dev Spaces. Source: `openshift/oc-mirror`,
  branch `release-4.22`, `internal/pkg/operator/catalog_handler.go` (the `skipDependencies`
  field exists in the API but this code path does not read it).
- **Default channel.** If the mirrored channel is not the package's default channel, the package
  needs `defaultChannel`, otherwise oc-mirror stops with "the default channel ... was filtered
  out". Source: `github.com/sherine-k/catalog-filter` v0.0.5 (used by oc-mirror 4.22),
  `pkg/filter/mirror-config/v1alpha1/mirror-filter.go`.
- **Images that come with the operators need no entry.** For example, the OpenShift AI bundle
  lists the vLLM images (Red Hat AI Inference 3.5.0), the llm-d scheduler, KServe, maas-api,
  maas-controller, the payload processor, Eval Hub, the NeMo Guardrails server and the KServe
  storage initializer (149 related images in `rhods-operator.3.5.2`). The Dev Spaces bundle lists
  che-code and the Universal Developer Image. The NVIDIA bundle lists the driver images.
- **Not mirrored by oc-mirror:** model files that the optional Inkling and Nemotron models load
  from S3, Python or Ansible packages for the workspaces, the Cline extension (see
  [`clients/cline/`](../clients/cline/README.md)), and Helm charts from OCI registries (see
  below).

## Versions

The versions match the `startingCSV` of the Subscriptions in
[`manifests/00-operators/`](../manifests/00-operators/README.md) and
[`manifests/06-usage-logging/logging-operator/subscription.yaml`](../manifests/06-usage-logging/logging-operator/subscription.yaml),
and the pins in [`scripts/prereq-check.sh`](../scripts/prereq-check.sh). If you change one, change
the others: a Subscription whose `startingCSV` is not in the mirrored catalog never installs.
[`hack/check-pins.py`](../hack/check-pins.py) compares the three.

`minVersion` and `maxVersion` are bundle versions (`oc get csv -o jsonpath='{.spec.version}'`), not
CSV names. With both set to the same value, exactly one bundle is mirrored per package, and OLM
cannot update anything until you mirror a newer version.

## Run oc-mirror v2

Use the `oc-mirror` binary for OpenShift 4.22 on a host with access to the source registries.
It needs a pull secret for `registry.redhat.io` (from the Red Hat Hybrid Cloud Console) and
credentials for the mirror registry, in `${XDG_RUNTIME_DIR}/containers/auth.json` or passed with
`--authfile`. The optional entries also need access to `docker.io` and `quay.io`.

Expected size: about 130 GB for the three main ModelCars, 10 GB for the optional vLLM image,
the optional Granite Guardian ModelCar and the operator images. Check the free space of the archive directory and the mirror registry.

### Partially disconnected: mirror to mirror

The host reaches both the internet and the mirror registry:

```bash
oc-mirror --v2 -c mirror/imageset-config.yaml \
  --workspace file:///data/oc-mirror/workspace \
  docker://<mirror-registry>/<namespace>
```

### Fully disconnected: mirror to disk, then disk to mirror

1. On the connected host, write the images to an archive:

   ```bash
   oc-mirror --v2 -c mirror/imageset-config.yaml file:///data/oc-mirror/archive
   ```

2. Move `/data/oc-mirror/archive` (the `mirror_*.tar` files and `working-dir/`) into the
   disconnected network by your approved transfer process. Copy `imageset-config.yaml` too.

3. On a host in the disconnected network, push the archive to the mirror registry:

   ```bash
   oc-mirror --v2 -c mirror/imageset-config.yaml \
     --from file:///data/oc-mirror/archive \
     docker://<mirror-registry>/<namespace>
   ```

### Check before a large run

`--dry-run` lists what would be mirrored without copying images. It still reads the catalogs,
so it needs the same credentials:

```bash
oc-mirror --v2 -c mirror/imageset-config.yaml --dry-run \
  --workspace file:///data/oc-mirror/workspace docker://<mirror-registry>/<namespace>
# then read working-dir/dry-run/mapping.txt and missing.txt
```

To test: the dry run lists both Service Mesh images (`istio-pilot-rhel9`, `istio-proxyv2-rhel9`)
from the `servicemeshoperator3` bundle. If it does, the two safety-net entries in
`additionalImages` can go.

## Apply the generated resources

oc-mirror writes the cluster resources to `<workspace or archive>/working-dir/cluster-resources/`:

| File | Content |
| --- | --- |
| `idms-oc-mirror.yaml` | `ImageDigestMirrorSet`: maps the source registries (`registry.redhat.io`, `registry.access.redhat.com`, `quay.io`, `docker.io`, `nvcr.io` and others) to the mirror |
| `itms-oc-mirror.yaml` | `ImageTagMirrorSet`, only if an image was mirrored by tag (not expected here: every entry is by digest) |
| `cs-redhat-operator-index-v4-22.yaml` | `CatalogSource` for the filtered Red Hat catalog |
| `cs-certified-operator-index-v4-22.yaml` | `CatalogSource` for the filtered certified catalog (NVIDIA GPU Operator) |
| `cc-*.yaml` | `ClusterCatalog` for OLM v1; not used by this repository |

Review the files, then apply them as a cluster administrator:

```bash
oc apply -f <workspace>/working-dir/cluster-resources/idms-oc-mirror.yaml
oc apply -f <workspace>/working-dir/cluster-resources/cs-redhat-operator-index-v4-22.yaml
oc apply -f <workspace>/working-dir/cluster-resources/cs-certified-operator-index-v4-22.yaml

# Read-only checks
oc get imagedigestmirrorset
oc get catalogsource -n openshift-marketplace \
  -o custom-columns=NAME:.metadata.name,STATE:.status.connectionState.lastObservedState
oc get packagemanifest rhods-operator -n openshift-marketplace \
  -o jsonpath='{.status.catalogSource}{"  "}{.status.channels[*].name}{"\n"}'
```

On a standalone cluster, a new or changed `ImageDigestMirrorSet` makes the Machine Config
Operator update the registry configuration on every node. On hosted control planes, the mirror
configuration of a hosted cluster is set on its `HostedCluster` resource
(`spec.imageContentSources`) in the management cluster. Agree with the management cluster
administrators how the content of `idms-oc-mirror.yaml` gets there (to test: an
`ImageDigestMirrorSet` applied inside the hosted cluster alone is expected not to reach the
nodes). The CatalogSources are applied inside the hosted cluster as shown.

### Catalog source name in stage 00

oc-mirror names each CatalogSource `cs-<catalog repository>-<tag>`, with dots replaced by
dashes: `cs-redhat-operator-index-v4-22` and `cs-certified-operator-index-v4-22` for this file
(source: `internal/pkg/clusterresources/clusterresources.go`, branch `release-4.22`). The
Subscriptions in stage 00 and in `manifests/06-usage-logging/logging-operator/` name a catalog in
`spec.source`. Use one of these approaches:

- **Keep the generated names** and set them in the Kustomize Component
  `manifests/00-operators/catalog-source/kustomization.yaml`: replace `redhat-operators` with
  `cs-redhat-operator-index-v4-22` and `certified-operators` with
  `cs-certified-operator-index-v4-22` (NVIDIA GPU Operator). Every operator directory of stage 00
  and `06-usage-logging/logging-operator/` include this Component.
- **Rename** the generated CatalogSources to `redhat-operators` and `certified-operators` before
  you apply them, after disabling the default sources
  (`oc patch operatorhub cluster --type merge -p '{"spec":{"disableAllDefaultSources":true}}'`).
  The Subscriptions then work unchanged.

The ingress operator also names a catalog for Service Mesh 3 (`GATEWAY_API_OPERATOR_CATALOG`,
`redhat-operators` on OpenShift 4.22.24). Renaming keeps that name valid. To test on an
air-gapped cluster with the generated names: `oc get gatewayclass openshift-default` shows
`ControllerInstalled=True`. The prerequisite check script
([`scripts/prereq-check.sh`](../scripts/prereq-check.sh)) reports whether that catalog exists.

## Helm chart for stage 01

The OpenShift AI GitOps chart `oci://registry.redhat.io/rhai/rhai-on-openshift-chart` is an OCI
artifact. oc-mirror v2 mirrors Helm charts only from HTTP chart repositories or local
directories, not from OCI registries. Copy it with Helm instead (to test):

```bash
helm pull oci://registry.redhat.io/rhai/rhai-on-openshift-chart --version <chart-version>
# in the disconnected network:
helm push rhai-on-openshift-chart-<chart-version>.tgz oci://<mirror-registry>/<namespace>/rhai
```

The chart creates Subscriptions and OpenShift AI resources; its images come from the operator
bundles above. Set the chart's catalog source value to the mirrored catalog (see stage 01).

## Entries and what they are for

### Operator packages

| Package | Channel | Version | Catalog | Used by | Required |
| --- | --- | --- | --- | --- | --- |
| `rhods-operator` | `stable-3.5` | 3.5.2 | Red Hat | OpenShift AI, MaaS (stages 01 to 09) | yes |
| `rhcl-operator` | `stable-1.4` | 1.4.4 | Red Hat | Connectivity Link: API keys, token limits (stage 03) | yes |
| `authorino-operator` | `stable` | 1.4.4 | Red Hat | dependency of `rhcl-operator` | yes |
| `limitador-operator` | `stable` | 1.4.3 | Red Hat | dependency of `rhcl-operator` | yes |
| `dns-operator` | `stable` | 1.4.3 | Red Hat | dependency of `rhcl-operator` | yes |
| `servicemeshoperator3` | `stable` | 3.3.8 | Red Hat | istiod and gateway proxy for Gateway API, installed by the ingress operator (stage 03) | yes |
| `openshift-cert-manager-operator` | `stable-v1` | 1.21.0 | Red Hat | OpenShift AI prerequisite | yes |
| `leader-worker-set` | `stable-v1.0` | 1.0.1 | Red Hat | OpenShift AI prerequisite (multi-node deployments) | yes |
| `nfd` | `stable` | 4.22.0-202612081239 | Red Hat | GPU node labels | yes |
| `cluster-observability-operator` | `stable` | 1.5.6 | Red Hat | OpenShift AI monitoring, console log view (stage 06) | yes |
| `opentelemetry-product` | `stable` | 0.158.0-202611240509 | Red Hat | OpenShift AI monitoring, MaaS usage logging (stage 06) | yes |
| `loki-operator` | `stable-6.6` | 6.6.3 | Red Hat | LokiStack `usage` (stage 06) | yes |
| `gpu-operator-certified` | `v26.7` | 26.7.3 | certified | NVIDIA GPU Operator | yes |
| `devspaces` | `stable` | 3.31.5 | Red Hat | OpenShift Dev Spaces for Cline | yes, for the client |
| `devworkspace-operator` | `fast` | 1.1.1 | Red Hat | dependency of `devspaces` | yes, for the client |
| `cluster-logging` | `stable-6.6` | 6.6.3 | Red Hat | forwarding of maas-api events and the API audit log (stage 06) | optional |
| `tempo-product` | `stable` | 0.22.0-6 | Red Hat | OpenShift AI tracing | optional |
| `metallb-operator` | `stable` | 4.22.0-202612090832 | Red Hat | gateway address without a platform load balancer (stage 03 `metallb/`) | optional |
| `openshift-gitops-operator` | `latest` | 1.22.5 | Red Hat | applying the stages with Argo CD | optional |

Not included: `odf-operator` and `rhbk-operator`, which the development cluster uses for storage
and as an identity stand-in. Add the operator of your block and object storage if it comes from
OLM.

### Additional images

| Image | Used by | Required |
| --- | --- | --- |
| `registry.redhat.io/rhai/modelcar-redhatai-gemma-4-31b-it-fp8-block@sha256:45e688d4...` | stage 04 `h200/`, `h200-l40s/` (Gemma 4 31B on H200) | yes, with H200 |
| `registry.redhat.io/rhai/modelcar-gpt-oss-120b-essential@sha256:1883d22b...` | stage 04 `h200/`, `l40s/gpt-oss-120b/` | yes, if you serve gpt-oss-120b |
| `registry.redhat.io/rhai/modelcar-redhatai-gemma-4-31b-it-fp8-dynamic@sha256:8ad03657...` | stage 04 `l40s/gemma-4-31b/`, `h200-l40s/`; stage 08 `tokenizer/copy-job.yaml` | yes, with L40S |
| `docker.io/vllm/vllm-openai@sha256:2bc6605f...` | stage 04 `inkling-2-mini/`, `nemotron-3-5-super-vl/` (upstream vLLM 0.35.0, not supported by Red Hat) | optional |
| `registry.redhat.io/rhai/modelcar-granite-guardian-3-2-5b@sha256:331f3819...` | stage 09 `granite-model/l40s/` (Granite Guardian for harm moderation, drafted, not tested) | optional |
| `registry.redhat.io/rhel9/postgresql-16@sha256:927a2003...` | PoC PostgreSQL for the MaaS API key store (`manifests/03-gateway-maas/maas-db/postgres-poc/`); safety net, the OpenShift AI bundle should bring it | optional, if no existing PostgreSQL |
| `registry.redhat.io/openshift-service-mesh/istio-pilot-rhel9@sha256:0da1ad17...` | istiod for Gateway API, as observed on OpenShift 4.22.24 | safety net, see above |
| `registry.redhat.io/openshift-service-mesh/istio-proxyv2-rhel9@sha256:c0b1b941...` | gateway proxy (`maas-default-gateway`), as observed on OpenShift 4.22.24 | safety net, see above |
| `quay.io/evalhub/community-guidellm@sha256:f5b0eef6...` | stage 08 GuideLLM provider and Job | optional, benchmarks |
| `registry.access.redhat.com/ubi9/python-312@sha256:60c08b34...` | `samples/network-troubleshooting/load-job.yaml` | optional, sample data |

The full digests are in `imageset-config.yaml`. To find new digest references after a change:

```bash
grep -rhoE '[a-z0-9.-]+\.[a-z]{2,}/[^ "@]+@sha256:[0-9a-f]{64}' manifests samples clients \
  | sort -u
```

Images that `dev/` uses (Splunk) are for development clusters only and are not listed.

## Keep in mind

- **Digest references only.** An `ImageDigestMirrorSet` redirects pulls by digest. A pull by tag
  still goes to the source registry and fails on an air-gapped cluster. Every manifest in this
  repository references images by digest for this reason (for example the GuideLLM provider,
  see stage 08).
- **Service Mesh 3 follows the OpenShift version.** After a cluster update, check
  `GATEWAY_API_OPERATOR_VERSION` on the ingress operator and the istiod and proxy digests in
  `openshift-ingress`, and mirror again if they changed.
- **Incremental runs.** Keep the workspace (`working-dir/`) between runs. oc-mirror v2 then
  copies only what changed.
