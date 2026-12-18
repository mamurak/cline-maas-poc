# Stage 02: identity and groups

Users log in to OpenShift (console, OpenShift AI dashboard, Dev Spaces, `oc`) with their
directory account through an LDAP identity provider (Active Directory over LDAPS). OpenShift
groups, synced from directory groups, decide which MaaS subscription a user gets (stage 05) and
who administers OpenShift AI.

Status: `auth/` drafted and applied on the development cluster. `ldap/` and `group-sync/`
drafted, server dry run on the development cluster, **to test** against a directory (the
development cluster has none).

## Directories

| Directory | Content | Status |
| --- | --- | --- |
| `auth/` | OpenShift AI dashboard access (`Auth`): administrator group and allowed groups | applied on the development cluster |
| `ldap/` | OAuth LDAP identity provider (full object and JSON patch), bind password Secret template, CA ConfigMap template | dry run, to test |
| `group-sync/` | LDAPSyncConfig (Active Directory schema) with group name mapping, hourly CronJob with a least-privilege ServiceAccount, Secret and CA templates | dry run (namespaced objects in an existing namespace, because a dry run does not create the Namespace), to test |

Groups:

| OpenShift group (placeholder) | Purpose |
| --- | --- |
| `rhoai-admins` | OpenShift AI administrators |
| `admins` | MaaS subscription for administrators |
| `team-a`, `team-b` | MaaS subscriptions per consumer team |

The group sync maps each directory group DN to one of these names, so stage 02 `auth/` and
stage 05 work without changes. If you choose other names, change them in `auth/`, stage 05 and
`group-sync/sync-config.yaml` together.

## Prerequisites

- Stage 01 is complete (the OpenShift AI `Auth` object `auth` exists after the DataScienceCluster
  is reconciled).
- LDAPS (port 636) reachable from the cluster nodes (OAuth server pods) and from the
  `ldap-group-sync` pod network.
- A directory service account with read access to users and groups, and the PEM chain of the CA
  that issued the LDAPS certificates.
- The directory groups for the four OpenShift groups exist.

## Placeholders

| Placeholder | File | Meaning |
| --- | --- | --- |
| `<ldap-host>` | `ldap/oauth.yaml`, `ldap/identity-provider-patch*.json`, `group-sync/sync-config.yaml` | Host name of the domain controllers (or their load-balanced name) for LDAPS |
| `DC=corp,DC=example,DC=com` | same files | Base DN of the user search |
| `CN=svc-openshift-ldap,OU=Service Accounts,...` | same files | Bind DN of the directory service account |
| `corp-ad` | `ldap/oauth.yaml`, `ldap/identity-provider-patch*.json` | Identity provider name (login page, identity prefix) |
| `CN=maas-*,OU=Groups,...` | `group-sync/sync-config.yaml` (mapping and whitelist) | DNs of the directory groups mapped to `rhoai-admins`, `admins`, `team-a`, `team-b` |
| `<bind-password>` | `*/bind-password-secret-template.yaml` | Password of the bind account (never in git) |
| `<PEM CA chain ...>` | `*/ca-configmap-template.yaml` | CA chain of the LDAPS certificates |
| `digest: sha256:38d26e...` | `group-sync/kustomization.yaml` | Digest of the cluster's `cli` image (this value is OpenShift 4.22.24) |
| `schedule: "17 * * * *"` | `group-sync/cronjob.yaml` | Sync interval (hourly) |

## Apply

Manual:

1. Secret and CA ConfigMap for the identity provider (from the `ldap/` templates):

   ```bash
   oc create secret generic ldap-bind-password -n openshift-config \
     --from-literal=bindPassword='<bind-password>'
   oc create configmap ldap-ca -n openshift-config --from-file=ca.crt=<ad-ca-chain.pem>
   ```

2. Identity provider. Check which providers exist:

   ```bash
   oc get oauth cluster -o jsonpath='{.spec.identityProviders[*].name}{"\n"}'
   ```

   - Providers exist and must stay: append LDAP with the JSON patch.

     ```bash
     oc patch oauth cluster --type json --patch-file manifests/02-identity/ldap/identity-provider-patch.json
     ```

   - The list is empty (output is an empty line): the append path does not exist yet; use
     `identity-provider-patch-first.json` instead, or apply the full object.
   - LDAP is to be the only provider: `oc apply -k manifests/02-identity/ldap`. This **replaces
     all identity providers**.

   Run the patch only once: each run appends another copy, and the OAuth server rejects two
   providers with the same name.

3. Group sync: Secret and CA ConfigMap in its namespace, then the CronJob.

   ```bash
   oc create namespace ldap-group-sync
   oc create secret generic ldap-bind-password -n ldap-group-sync \
     --from-literal=bindPassword='<bind-password>'
   oc create configmap ldap-ca -n ldap-group-sync --from-file=ca.crt=<ad-ca-chain.pem>
   oc get istag cli:latest -n openshift -o jsonpath='{.image.dockerImageReference}{"\n"}'
   # put that digest into group-sync/kustomization.yaml, then
   oc apply -k manifests/02-identity/group-sync
   oc create job --from=cronjob/ldap-group-sync ldap-group-sync-initial -n ldap-group-sync
   ```

4. Dashboard access:

   ```bash
   oc kustomize manifests/02-identity/auth    # review
   oc apply -k manifests/02-identity/auth
   ```

   `auth.yaml` replaces the operator defaults (`rhods-admins`, `system:authenticated`):
   `rhoai-admins` administers OpenShift AI, and only members of the MaaS groups can open the
   dashboard. Users need the dashboard to create and revoke their API keys.

GitOps (Argo CD):

- Application `02-group-sync`: path `group-sync/` (Namespace first: Argo CD orders Namespaces
  before namespaced objects). The two Secrets and ConfigMaps from the templates stay manual, or
  come from your secret management (for example External Secrets or Sealed Secrets).
- Application `02-auth`: path `auth/`, after stage 01.
- `ldap/` only if Argo CD owns the OAuth object, with every identity provider listed in
  `oauth.yaml`. Otherwise the JSON patch stays a manual step.

## Verify

```bash
oc get oauth cluster -o jsonpath='{.spec.identityProviders[*].name}{"\n"}'
oc get pods -n openshift-authentication            # new pods after the change
oc get jobs -n ldap-group-sync
oc logs -n ldap-group-sync job/ldap-group-sync-initial
oc get groups rhoai-admins admins team-a team-b
oc get group team-a -o jsonpath='{.metadata.annotations}{"\n"}'
oc get auth.services.platform.opendatahub.io auth -o jsonpath='{.spec}{"\n"}'
```

To test a user's login without touching your own session:

```bash
KUBECONFIG=$(mktemp) oc login "$(oc whoami --show-server)" -u <user>   # prompts for the password
```

Expected (**to test**, no directory on the development cluster):

- The provider list contains `corp-ad`; the `oauth-openshift` pods restart within a few minutes.
- The login page offers `corp-ad`; a login with a directory account succeeds and creates the
  user `<sAMAccountName>`. `oc auth whoami` in that session lists the user's groups.
- The job completes; its log lists `group/team-a` and the other groups. The groups carry the
  annotations `openshift.io/ldap.uid` (the directory group DN) and `openshift.io/ldap.url`,
  and their members are the `sAMAccountName` values.
- Dashboard: a member of `team-a` opens the dashboard without administrator settings; a member of
  `rhoai-admins` sees the administrator settings.

## Troubleshooting

| Symptom | Cause | Action |
| --- | --- | --- |
| `oc patch` fails with "doesn't have path /spec/identityProviders/-" or similar | No provider list yet | Use `identity-provider-patch-first.json` |
| Other providers disappeared | `ldap/` applied with `oc apply` | Restore them (`oc edit oauth cluster`); use the JSON patch |
| Authentication operator `Degraded`, message about the LDAP provider | Missing Secret or ConfigMap in `openshift-config`, wrong key names | Check `bindPassword` and `ca.crt` keys: `oc get co authentication -o yaml` |
| Login fails with "invalid login or password" for valid users | Bind DN or password wrong, filter excludes the user, or base DN wrong | Check the `oauth-openshift` pod logs; test the search with `ldapsearch` from a host with network access |
| `x509: certificate signed by unknown authority` in logs | CA chain incomplete | Put the full chain (root and intermediates) into `ca.crt` |
| Group sync job fails with `forbidden` on groups | ClusterRoleBinding missing | Apply `group-sync/` again |
| Groups are empty although users are members | User names differ between login and sync, or nested membership | Keep `userNameAttributes` equal to `preferredUsername`; see `NOTES.md` for nested groups |
| A user still has old MaaS access after leaving a group | MaaS API keys keep the groups from key creation | The user creates a new key and revokes the old one (see below) |

MaaS API keys keep the groups the user had when the key was created. After a membership change
(and the next group sync), the user creates a new key and revokes the old one.

Design notes, alternatives and observations: [`NOTES.md`](NOTES.md).
