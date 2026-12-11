# Stage 02: identity and groups

Users log in to OpenShift (console, OpenShift AI dashboard, Dev Spaces, `oc`) with their
directory account through an LDAP identity provider (for example Active Directory). OpenShift
groups, synced from directory groups, decide which MaaS subscription a user gets (stage 05) and
who administers OpenShift AI.

| Directory | Content | Status |
|---|---|---|
| `auth/` | OpenShift AI dashboard access (`Auth`): administrator group and allowed groups | drafted |
| `ldap/` | LDAP identity provider over LDAPS, CA ConfigMap, bind Secret template | planned |
| `group-sync/` | LDAP group sync (sync configuration and CronJob) | planned |

## Groups

| OpenShift group (placeholder) | Purpose |
|---|---|
| `rhoai-admins` | OpenShift AI administrators |
| `admins` | MaaS subscription for administrators |
| `team-a`, `team-b` | MaaS subscriptions per consumer team |

The OpenShift group names come from the group sync. Replace the placeholders in `auth/` and
stage 05 with the synced names.

MaaS API keys keep the groups the user had when the key was created. After a membership change
(and the next group sync), the user creates a new key and revokes the old one.

## Prerequisites

- Stage 01 is complete (the OpenShift AI `Auth` object `auth` exists).
- The groups exist in OpenShift, through the group sync or created by hand.

## Dashboard access

```bash
oc kustomize manifests/02-identity/auth    # review
oc apply -k manifests/02-identity/auth
```

`auth.yaml` replaces the operator defaults (`rhods-admins`, `system:authenticated`):
`rhoai-admins` administers OpenShift AI, and only members of the MaaS groups can open the
dashboard. Users need the dashboard to create and revoke their API keys.

## Checks (read-only)

```bash
oc get oauth cluster -o jsonpath='{.spec.identityProviders[*].name}{"\n"}'
oc get groups
oc get auth.services.platform.opendatahub.io auth -o jsonpath='{.spec}{"\n"}'
```

To test a user's login without touching your own session:

```bash
KUBECONFIG=$(mktemp) oc login "$(oc whoami --show-server)" -u <user>   # prompts for the password
```

Expected: the login succeeds, and `oc auth whoami` in that session lists the user's groups.

## Observed on the development cluster

The development cluster has no directory. It uses an htpasswd identity provider with groups
created by hand, see [the development cluster reference](../../reference/dev-cluster/README.md#setting-up-user-access-on-the-development-cluster).
`auth/` was applied unchanged on 11 December 2026 and the `Auth` object accepted the new lists.
To test: dashboard login as a member of `team-a` (expected: dashboard opens, no administrator
settings) and of `rhoai-admins` (expected: administrator settings visible).
