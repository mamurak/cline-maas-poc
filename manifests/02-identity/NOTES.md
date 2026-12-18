# Stage 02: notes

Design reasoning, alternatives and development cluster observations for
[the stage README](README.md).

## Identity provider

- **LDAP over LDAPS** (`ldaps://...:636`, `insecure: false`) with a CA ConfigMap: bind password
  and user names do not cross the network in clear text.
- **Attributes:** `id: dn`, `preferredUsername: sAMAccountName`, `mappingMethod: claim`. The
  OpenShift user name is the `sAMAccountName`, which the group sync also uses. `dn` as identity
  is the documented default but changes when an account moves to another OU, which creates a new
  identity and orphans the old user's settings. `objectGUID` is stable but binary; to test
  whether it works as `id` with this OpenShift release. Expected: a stable identity after an OU
  move.
- **Filter:** enabled user objects only (`userAccountControl` bit 2 not set). Restricting login
  to members of the MaaS groups is possible with `memberOf` clauses in the URL filter; then
  users outside the groups cannot log in at all, which also keeps the user list small.
- **Replace or append:** the OAuth `cluster` object holds all identity providers in one list.
  `oc apply` and Argo CD replace that list. `identity-provider-patch.json` appends one entry;
  `identity-provider-patch-first.json` creates the list when it does not exist. Both are
  generated from `oauth.yaml`; keep them in sync when you change the provider.
- **Server dry run:** `oc apply -k ldap --dry-run=server` and the JSON patch with
  `--dry-run=server` were accepted by the development cluster (OpenShift 4.22.24) on
  18 December 2026. The OAuth object was not changed. Note: `oc patch --dry-run=server` prints
  `patched` without the "(server dry run)" suffix; check with `oc get oauth cluster` that nothing
  changed.
- **Group sync dry run:** `oc apply -k group-sync --dry-run=server` accepts the Namespace and the
  cluster RBAC, but rejects the namespaced objects because a dry run does not create the
  Namespace. The ServiceAccount, ConfigMap and CronJob were accepted with the namespace changed
  to an existing one (18 December 2026). On a cluster where the Namespace exists, or with a real
  apply, the directory applies in one step.

## Group sync

- **Schema `activeDirectory`:** membership comes from the `memberOf` attribute of the users;
  no group query is needed. Only direct membership is synced. For nested groups use the
  `augmentedActiveDirectory` schema (adds a groups query) or a users filter with the matching
  rule in chain (`memberOf:1.2.840.113556.1.4.1941:=<group DN>`) per group; to test.
- **Whitelist and mapping:** `--whitelist` limits the sync to the four MaaS groups;
  `groupUIDNameMapping` gives them the OpenShift names this repository uses. Without the
  mapping the OpenShift group would be named after the directory group's `cn`.
- **No pruning:** the sync replaces the member list of every synced group, so removed members
  disappear at the next run. `oc adm prune groups` (deletes OpenShift groups whose directory
  group is gone) needs the verb `delete` and is not scheduled here.
- **Least privilege:** the ClusterRole allows `get`, `list`, `create`, `update` and `patch` on
  `user.openshift.io` groups only. `oc` in the pod uses the in-cluster ServiceAccount token.
- **Configuration check:** `oc adm groups sync --sync-config=<file> --whitelist=<file>` without
  `--confirm` parsed and validated `sync.yaml` up to the LDAP connection (placeholder host
  replaced by an unresolvable name) on 18 December 2026. The sync itself is to test.

### Image choice

The CronJob runs the `cli` image of the cluster release, by digest
(`oc get istag cli:latest -n openshift`). That image is part of the OpenShift release payload,
so it is already in the mirror and pulled through the ImageDigestMirrorSet; it needs no extra
mirroring and no internal image registry. The trade-off: after a cluster upgrade the CronJob
keeps the old `oc`, which still works for the sync; update the digest with the upgrade.

The alternative is the internal registry pull spec
`image-registry.openshift-image-registry.svc:5000/openshift/cli:latest`, which always follows
the cluster version. It needs the internal image registry to be enabled with storage, which
bare-metal and hosted control plane clusters often do not have (`managementState: Removed`), and
it is a tag, not a digest.

## Observed on the development cluster

The development cluster has no directory. On 11 December 2026 user access was set up with an
htpasswd identity provider as a stand-in (see `reference/dev-cluster/identity/`):

1. **htpasswd Secret:** five test users (`maas-admin`, `user-a1`, `user-a2`, `user-b1`, and
   `user-c1` in no group) with bcrypt hashes, stored as Secret `htpasswd-users` (key `htpasswd`)
   in `openshift-config`. The passwords are not part of this repository.
2. **Identity provider:** appended to the existing Keycloak provider, once, so that Keycloak
   stays in place:

   ```bash
   oc patch oauth cluster --type json -p '[{"op":"add","path":"/spec/identityProviders/-",
     "value":{"name":"htpasswd","mappingMethod":"claim","type":"HTPasswd",
     "htpasswd":{"fileData":{"name":"htpasswd-users"}}}}]'
   ```

   The OAuth server pods were replaced in about one minute. With `mappingMethod: claim`, user
   names must be unique across both providers.
3. **Groups by hand** instead of group sync (`reference/dev-cluster/identity/groups.yaml`), with
   the placeholder names of stages 02 and 05. The Keycloak user `admin` is also in `admins`, so
   that the cluster administrator keeps model access.
4. **`auth/`** applied unchanged on 11 December 2026; the `Auth` object accepted the new lists.
   Stage 05 `l40s/` was applied unchanged as well.

Each test user logged in with `oc` and showed the expected groups. To test: dashboard login as a
member of `team-a` (expected: dashboard opens, no administrator settings) and of `rhoai-admins`
(expected: administrator settings visible).
