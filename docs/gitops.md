# Applying the stages with GitOps

Every stage can be applied by hand (`oc apply -k`) or with Argo CD (OpenShift GitOps). Both
paths use the same directories. This page describes the GitOps path: which Applications to
create, in which order, and which steps stay manual because they act on objects that operators
create, or on Secrets.

Status: **to test**. The stage directories pass a server-side dry run on the development
cluster, and the stage READMEs describe the GitOps variant of each stage. The full sequence has
not been run through Argo CD.

## Repository layout for GitOps

This repository contains placeholders only. Keep your values out of it:

1. Create a private repository (or a private fork) that Argo CD can reach. In an air-gapped
   cluster, that is a Git server inside the network.
2. For each directory you apply, write an overlay there that uses the directory as its base and
   patches your values. See [`placeholders.md`](placeholders.md) for an example.
3. Run [`hack/check-placeholders.sh`](../hack/check-placeholders.sh) on each overlay before you
   commit it.
4. Point every Argo CD Application at an overlay in the private repository.

The OpenShift AI GitOps chart (`oci://registry.redhat.io/rhai/rhai-on-openshift-chart`) can
install the operators and OpenShift AI instead of stages 00 and 01. This repository has no values
file for it yet; stages 00 and 01 provide the same objects as plain manifests.

## Applications and order

Create one Application per row. Order them with the annotation
`argocd.argoproj.io/sync-wave` on the Applications (app of apps), or sync them one after the
other. A row marked "manual before" needs the manual steps of the previous rows done first.

| Wave | Application | Path (your overlay of) | Manual steps (see below) |
|---|---|---|---|
| 0 | `00-operators` | `manifests/00-operators/required` (plus `devspaces`, `tempo`, `metallb`) | InstallPlan approval |
| 1 | `00-gpu-instances` | `manifests/00-operators/gpu-instances` | manual before: every CSV `Succeeded` |
| 1 | `01-uwm` (only if Argo CD may own the ConfigMap) | `manifests/01-rhoai/user-workload-monitoring` | otherwise merge by hand |
| 2 | `01-dsci` | `manifests/01-rhoai/dsci` (or `tracing`) | |
| 3 | `03-gateway` | `manifests/03-gateway-maas/gateway/<variant>` | gateway TLS Secret |
| 3 | `03-connectivity-link` | `manifests/03-gateway-maas/connectivity-link` | Authorino steps after Kuadrant is `Ready` |
| 3 | `03-maas-db` | `manifests/03-gateway-maas/maas-db/infra-namespace` (option B: plus `postgres-poc`) | `postgres-creds`, `maas-db-config` Secrets |
| 4 | `01-dsc` | `manifests/01-rhoai/datasciencecluster` and `dashboard` | manual before: the wave 3 steps. MaaS telemetry patch after |
| 5 | `02-group-sync` | `manifests/02-identity/group-sync` | bind Secret and CA ConfigMap |
| 5 | `02-auth` | `manifests/02-identity/auth` | |
| 5 | `02-ldap` (only if Argo CD owns the OAuth object) | `manifests/02-identity/ldap` | otherwise patch by hand; bind Secret and CA ConfigMap |
| 5 | `06-lokistack` | `manifests/06-usage-logging/lokistack/base` (or `custom-ca`) | S3 Secret; usage logging patch after |
| 5 | `06-audit` (optional) | `manifests/06-usage-logging/logging-operator`, then `audit-forwarding` and `logging-console` | InstallPlan approval |
| 5 | `clients-devspaces` (optional) | `clients/cline/devspaces/checluster/<variant>` | manual before: Dev Spaces CSV `Succeeded`; publishing the Cline VSIX to Open VSX |
| 6 | `04-models` | the stage 04 directory of your profile, or later the stage 07 overlay | |
| 7 | `05-subscriptions` | the stage 05 directory of your profile, or later the stage 09 `maas-access` directory | |
| 8 | `08-evalhub` (optional) | `manifests/08-evalhub/namespace`, `evalhub` (and `tokenizer` or `tokenizer-h200`) | MaaS API key and S3 Secrets, provider registration, benchmark jobs |
| 8 | `09-guardrails` (optional) | the directories of your stage 09 path, except `maas-access` (that is the `05-subscriptions` Application) | MaaS API key of the technical account, gateway credential Secrets |

The directories per profile are in [`profiles.md`](profiles.md).

## One Application per set of objects

Some directories create the same objects with different content (see "Directories that replace
each other" in [`profiles.md`](profiles.md)). Never let two Applications manage the same objects:
they would overwrite each other on every sync.

- **Stage 07:** change the path of the `04-models` Application to
  `07-llmd-scaling/<gpu>/intelligent`. To run the baseline, change it to
  `07-llmd-scaling/<gpu>/random`, and back after the benchmark.
- **Stage 09:** change the path of the `05-subscriptions` Application to the matching
  `09-guardrails/maas-access/*` directory.

## Manual steps

These steps stay manual with GitOps, or move to your secret management tool (for example
External Secrets or Sealed Secrets). Each stage README has the commands.

| Stage | Step | Why it is not in Git |
|---|---|---|
| 00 | Approve the InstallPlan of each pinned CSV | `installPlanApproval: Manual` keeps the versions pinned |
| 01 | Merge `enableUserWorkload: true` into an existing `cluster-monitoring-config` | The directory would replace the whole ConfigMap |
| 02 | Bind password Secret and LDAPS CA ConfigMap (two namespaces) | Secret; CA chain is environment-specific |
| 02 | JSON patch of the `OAuth` object | Unless Argo CD owns the whole object |
| 03 | Gateway TLS Secret | Secret (or a cert-manager Certificate in your overlay) |
| 03 | Authorino Service annotation, TLS listener patch, `SSL_CERT_FILE` on the `authorino` Deployment | Operator-created objects, changed only after Kuadrant is `Ready` |
| 03 | `postgres-creds` and `maas-db-config` Secrets | Secrets |
| 03 | MaaS telemetry patch on `MaasTenantConfig default-tenant` | Operator-created object |
| 06 | S3 Secret (and CA ConfigMap) for the LokiStack | Secret |
| 06 | Usage logging patch on `Config default` | Operator-created object |
| 06 | InstallPlan approval of the logging operator | As stage 00 |
| 08 | MaaS API key and S3 Secrets, provider registration, benchmark jobs | Secrets; API calls to Eval Hub |
| Client | Publish the Cline VSIX to the internal Open VSX registry (or install it from a file) | Binary artifact from outside the network |
| 09 | MaaS API key of the technical account, `maas-api-key`, `*-moderation-credentials` Secrets | Secrets created from cluster state |

Argo CD does not manage the objects that the manual steps change (the Authorino Service and
Deployment, `MaasTenantConfig`, `Config default`), so it does not revert those changes.

## Sync options

| Setting | Where | Why |
|---|---|---|
| `SkipDryRunOnMissingResource=true` | `00-gpu-instances` (if combined with `00-operators`), `01-dsc` (dashboard), `06-audit` | The CRDs or the target objects appear only after an operator or the DataScienceCluster runs |
| `Delete=false` (already set in the manifests) | DSCInitialization, DataScienceCluster, dashboard configuration | Deleting the Application does not remove OpenShift AI |
| `ignoreDifferences` on `/spec/subjects/users` (`MaaSAuthPolicy`) and `/spec/owner/users` (`MaaSSubscription`) | `05-subscriptions` | The MaaS controller removes the empty `users: []` lists. To test: with the entry, the Application stays in sync |

Example Application (fill in your repository; to test):

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: 05-subscriptions
  namespace: openshift-gitops
  annotations:
    argocd.argoproj.io/sync-wave: "7"
spec:
  project: default
  source:
    repoURL: https://<git-host>/<org>/<private-repo>.git
    targetRevision: main
    path: overlays/05-subscriptions
  destination:
    server: https://kubernetes.default.svc
  ignoreDifferences:
    - group: maas.opendatahub.io
      kind: MaaSAuthPolicy
      jsonPointers:
        - /spec/subjects/users
    - group: maas.opendatahub.io
      kind: MaaSSubscription
      jsonPointers:
        - /spec/owner/users
  syncPolicy:
    syncOptions:
      - RespectIgnoreDifferences=true
```

The Argo CD service account needs rights on the objects of each stage (cluster-scoped objects
such as Subscriptions, OAuth, DSCInitialization). With OpenShift GitOps, grant them to the
application controller of the Argo CD instance that manages the platform.
