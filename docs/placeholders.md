# Placeholders

Every environment value in this repository is a placeholder. Each stage README has a
"Placeholders" table with the file and the meaning of every value. This page lists where to
find them, shows how to keep your values outside the repository, and explains the check that
finds placeholders left in rendered manifests.

## Kinds of placeholders

| Kind | Examples | Found by `hack/check-placeholders.sh` |
|---|---|---|
| Angle brackets | `<s3-endpoint>`, `<bucket-name>`, `<ldap-host>`, `<db-host>` | yes |
| Documentation domains | `maas.example.com`, `apps.example.com`, `corp.example.com` | yes |
| Documentation IP ranges (RFC 5737) | `192.0.2.10`, `192.0.2.0/24` | yes |
| Sample secrets | `CHANGE-ME-...` | yes |
| Neutral names that work as they are, but that you probably change | `maas-models`, `admins`, `team-a`, `team-b`, `rhoai-admins`, `guardrails-service`, IdP name `corp-ad` | no |
| Directory DNs | `DC=corp,DC=example,DC=com`, `CN=maas-...,OU=Groups,...` | partly (`DC=example`; group and bind DNs in another domain are not matched) |
| Example storage class | `storageClassName: block-storage` (stage 03 PoC PostgreSQL, stage 06 LokiStack); PVCs stay `Pending` if it is left as is | yes |
| Cluster-specific values | catalog sources `redhat-operators` and `certified-operators`, `startingCSV` versions, `nvidia.com/gpu.product` values, the `cli` image digest in stage 02 | no |
| Example sizes and limits | token limits, `priority`, `costCenter`, `--max-model-len`, `replicas`, LokiStack size | no |

Values in the last three rows pass the check. Review them against the stage tables.

## Where the stage tables are

| Stage | Main placeholders | Table |
|---|---|---|
| Mirror | `<mirror-registry>`, `<namespace>`, `<workspace>` | [`mirror/README.md`](../mirror/README.md) |
| 00 Operators | catalog source names, `startingCSV` | [`00-operators`](../manifests/00-operators/README.md#placeholders) |
| 01 OpenShift AI | custom CA bundle, monitoring retention | [`01-rhoai`](../manifests/01-rhoai/README.md#placeholders) |
| 02 Identity | `<ldap-host>`, base and bind DNs, group DNs, IdP name, bind password, LDAPS CA | [`02-identity`](../manifests/02-identity/README.md#placeholders) |
| 03 Gateway and MaaS | `maas.example.com`, MetalLB address, gateway certificate, database connection, storage class, `captureUser` | [`03-gateway-maas`](../manifests/03-gateway-maas/README.md#placeholders) |
| 04 Models | GPU product label, context length, replicas; S3 values for the optional models | [`04-models`](../manifests/04-models/README.md#placeholders) |
| 05 Subscriptions | group names, token limits, `costCenter` | [`05-subscriptions`](../manifests/05-subscriptions/README.md#placeholders) |
| 06 Usage logging | S3 bucket, endpoint and credentials, storage class, SIEM receiver | [`06-usage-logging`](../manifests/06-usage-logging/README.md#placeholders) |
| 07 Scaling | model names from stage 04 | [`07-llmd-scaling`](../manifests/07-llmd-scaling/README.md#placeholders) |
| 08 Eval Hub | `maas.example.com`, S3 values, MaaS API key, provider ID | [`08-evalhub`](../manifests/08-evalhub/README.md#placeholders) |
| 09 Guardrails | `maas.example.com`, `MAAS_BASE_URL`, `apps.example.com`, MaaS API key, gateway token | [`09-guardrails`](../manifests/09-guardrails/README.md#placeholders) |
| Client | MaaS base URL, API key, gateway CA | [`clients/cline/`](../clients/cline/README.md) |

Secrets are never filled in inside the repository. Create them from the `*-template.yaml` files
with `oc create secret`, or with your secret management tool.

## Keep your values in an overlay

Do not edit the files in a clone that you might push. Write a Kustomize overlay that uses a
stage directory as its base and patches your values, in `local/` (ignored by git) or in a private
repository. Example for the stage 03 gateway:

```text
local/
  03-gateway/
    kustomization.yaml
```

```yaml
# local/03-gateway/kustomization.yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ../../manifests/03-gateway-maas/gateway/metallb
patches:
  - target:
      kind: Gateway
      name: maas-default-gateway
    patch: |-
      - op: test
        path: /spec/listeners/0/hostname
        value: maas.example.com
      - op: replace
        path: /spec/listeners/0/hostname
        value: maas.my-domain.test
```

The `test` operation stops the build if the base changes, so the patch never replaces the wrong
value. Check the listener index and the other objects of the directory with
`oc kustomize manifests/03-gateway-maas/gateway/metallb` first: the MetalLB address and the
Route variant carry the host name or address in other fields.

For Argo CD, put the overlays in a private repository and point the Applications there. A remote
base (`resources: - https://<git-host>/<org>/cline-maas-poc//manifests/...?ref=<tag>`) works
when Argo CD can reach a mirror of this repository. See [`gitops.md`](gitops.md).

## Check for leftover placeholders

[`hack/check-placeholders.sh`](../hack/check-placeholders.sh) renders each directory with
`oc kustomize` (local, no cluster access) or reads each file, and lists every line that still
matches the patterns of the rows marked "yes" in the table above:

```bash
hack/check-placeholders.sh local/03-gateway local/04-models
hack/check-placeholders.sh manifests/09-guardrails/topic-moderation/h200/config/config.yaml
```

The Dev Spaces template variables `<username>` and `<userid>` (for example
`template: <username>-devspaces` in the CheCluster) are valid values and are not reported.

Exit code 0: nothing found. 1: placeholders found. 2: usage error or a directory that does not
build. To accept a value on purpose (for example a host that really is in `example.com`), set
`PLACEHOLDER_IGNORE` to an extended regular expression:

```bash
PLACEHOLDER_IGNORE='CHANGE-ME-ONLY-IN-DEV' hack/check-placeholders.sh local/08-evalhub
```

Run it on the directory you are about to apply. The check does not find the values in the
"no" rows of the table above, and it does not see values in README commands, Secret templates
you fill in on the command line, or manual patches.
