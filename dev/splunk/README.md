# Splunk with the Splunk MCP Server (development only)

A small standalone Splunk Enterprise instance with the official Splunk MCP Server app, for
testing the network troubleshooting use case on a **development cluster**: Cline queries
Splunk through MCP, served by a model behind MaaS. The sample data and scenarios are in
[`samples/network-troubleshooting/`](../../samples/network-troubleshooting/).

This is not a stage of the reference implementation. In the target environment the
organisation's existing Splunk is used; see [Target environment](#target-environment).

> Splunk supports the `splunk/splunk` image on Docker only. Running it on OpenShift is not a
> supported configuration. Use it for synthetic test data only.

## What it deploys

| Object | Purpose |
| --- | --- |
| Namespace `splunk` | Everything below |
| ServiceAccount `splunk` and RoleBinding to `system:openshift:scc:nonroot-v2` | The image runs as the fixed user 41812, which `restricted-v2` does not allow. `nonroot-v2` allows it without `anyuid` |
| ConfigMap `splunk-defaults` (from `default.yml`) | splunk-ansible defaults: token authentication on (required by the MCP app), index `netops`, HEC on |
| StatefulSet `splunk` | Splunk Enterprise 10.6.2.5 by digest, 2 to 4 CPU, 8 to 12 GiB, volumes for `etc` (5 GiB) and `var` (50 GiB) on the default storage class |
| Service `splunk` | Ports 8000 (Splunk Web, HTTP), 8089 (management, self-signed TLS), 8088 (HEC, self-signed TLS) |
| Route `splunk` | Splunk Web over HTTPS (edge, router certificate), timeout 300 s |
| Secret `splunk-credentials` | Created by you, see `secret-template.yaml`: admin password and HEC token |

Tested on OpenShift 4.22.24 (AWS, connected) with Splunk 10.6.2.5 and Splunk MCP Server 2.2.0
on 11 December 2026.

## Prerequisites

- A development cluster that can pull `docker.io/splunk/splunk` (or a mirror of it) and has
  a default storage class.
- The Splunk MCP Server app, version 2.2.0 or later, downloaded from Splunkbase (app 7931,
  a splunk.com login is required). Keep the `.tgz` in `local/`, never in git.
- Splunk license: the image starts with a 60-day Enterprise trial (500 MB per day). When the
  trial ends, Splunk falls back to the Free license, which has no users and no
  authentication, so MCP tokens and the `mcp-netops` user stop working. Redeploy with new
  volumes before then, or install a Splunk developer license (`SPLUNK_LICENSE_URI`).

## Deploy

```bash
oc apply -f dev/splunk/namespace.yaml
oc create secret generic splunk-credentials -n splunk \
  --from-literal=admin-password="$(openssl rand -base64 24)" \
  --from-literal=hec-token="$(uuidgen)"
oc apply -k dev/splunk
oc rollout status statefulset/splunk -n splunk --timeout=10m
```

The first start runs the splunk-ansible provisioning and takes about 2 minutes. Keep the admin
password: `oc extract secret/splunk-credentials -n splunk --to=-`.

## Install the MCP Server app

```bash
export SPLUNK_PW=$(oc get secret splunk-credentials -n splunk -o jsonpath='{.data.admin-password}' | base64 -d)
oc cp local/splunk-mcp-server_220.tgz splunk/splunk-0:/opt/splunk/var/splunk-mcp-server.tgz
oc exec -n splunk splunk-0 -- curl -sk -u "admin:$SPLUNK_PW" \
  https://localhost:8089/services/apps/local \
  -d name=/opt/splunk/var/splunk-mcp-server.tgz -d filename=true -d update=true
oc exec -n splunk splunk-0 -- rm /opt/splunk/var/splunk-mcp-server.tgz
# Restart so that splunkd loads the app's REST handlers. The app stays on the etc volume.
oc delete pod splunk-0 -n splunk
oc wait --for=condition=Ready pod/splunk-0 -n splunk --timeout=10m
```

Check that the KV store is `ready` before you continue (it can take a minute after the pod is
ready). The MCP app stores its tokens there:

```bash
oc exec -n splunk splunk-0 -- curl -sk -u "admin:$SPLUNK_PW" \
  "https://localhost:8089/services/kvstore/status?output_mode=json" | grep -o '"status":"[a-z]*"'
```

## Create a least-privilege MCP user and token

The MCP client gets its own user, not admin. The role imports the standard `user` role
(search and the `rest` command, which the MCP tools use), adds `mcp_tool_execute`, and limits
searches to the `netops` index.

```bash
SPL() { oc exec -n splunk splunk-0 -- curl -sk -u "admin:$SPLUNK_PW" "$@"; }
B=https://localhost:8089/services
SPL $B/authorization/roles -d name=mcp_netops -d imported_roles=user \
  -d capabilities=mcp_tool_execute -d srchIndexesDefault=netops -d srchIndexesAllowed=netops
SPL $B/authentication/users -d name=mcp-netops \
  --data-urlencode "password=$(openssl rand -base64 24)" -d roles=mcp_netops
# One-time: create the key pair that encrypts MCP tokens (valid 90 days by default).
SPL -X POST "$B/mcp_token/key-pair?output_mode=json"
# Create an encrypted MCP token for mcp-netops, valid 60 days. It is shown only once.
SPL -H 'Content-Type: application/json' -X POST "$B/mcp_token/tokens?output_mode=json" \
  -d '{"username":"mcp-netops","expires_on":"+5184000s"}'
```

Keep the token in `local/` or a password manager. The same steps are available in the Splunk
MCP Server app in Splunk Web.

## Endpoints

| From | URL | TLS |
| --- | --- | --- |
| Anywhere, through the Route | `https://<route-host>/en-US/splunkd/__raw/services/mcp` | router certificate |
| Inside the cluster, Splunk Web | `http://splunk.splunk.svc:8000/en-US/splunkd/__raw/services/mcp` | none (dev only) |
| Inside the cluster, management port | `https://splunk.splunk.svc:8089/services/mcp` | Splunk self-signed |

Get the route host with `oc get route splunk -n splunk -o jsonpath='{.spec.host}'`. All three
use streamable HTTP with `Authorization: Bearer <MCP token>`. The server is stateless (no
session ID). Without a token the endpoint returns 401.

Quick test:

```bash
curl -s -X POST "https://<route-host>/en-US/splunkd/__raw/services/mcp" \
  -H "Authorization: Bearer $SPLUNK_MCP_TOKEN" -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

The app exposes 23 read-only tools, for example `splunk_run_query`, `splunk_get_indexes`,
`splunk_get_sourcetypes`, `splunk_get_metadata` and the alert tools. `splunk_run_query`
searches the **last 6 hours** unless the client passes `earliest_time` or the query contains
`earliest=`.

## Connect Cline

Tested on 11 December 2026 in a Dev Spaces workspace (Universal Developer Image) with the Cline
extension 4.1.22 and the Cline CLI 3.0.76, provider `openai-compatible` with Gemma 4 31B
through MaaS. Cline supports streamable HTTP directly, so `mcp-remote` is not needed.

Recent Cline versions keep their settings in `~/.cline/data/settings/`, shared by the
extension and the CLI. In the workspace terminal, add the server with the CLI (it writes
`cline_mcp_settings.json`):

```bash
read -rs SPLUNK_MCP_TOKEN   # paste the MCP token, it is not echoed
cline mcp add splunk "https://<route-host>/en-US/splunkd/__raw/services/mcp" \
  --transport streamableHttp --header "Authorization: Bearer $SPLUNK_MCP_TOKEN" --yes
cline config mcp            # lists: splunk [streamableHttp]
```

Resulting `~/.cline/data/settings/cline_mcp_settings.json`:

```json
{
  "mcpServers": {
    "splunk": {
      "transport": {
        "type": "streamableHttp",
        "url": "https://<route-host>/en-US/splunkd/__raw/services/mcp",
        "headers": {
          "Authorization": "Bearer <MCP token>"
        }
      }
    }
  }
}
```

Cline names the tools `splunk__<tool>`, for example `splunk__splunk_run_query`. Test from the
terminal without the IDE (uses the provider already configured in Cline; `-k` would overwrite
the saved API key, so leave it out):

```bash
mkdir -p /tmp/splunk-test && cd /tmp/splunk-test
cline -P openai-compatible -m <model-id> \
  "Use only the Splunk MCP tools. Which indexes and sourcetypes contain data, and for which time range?"
```

In the IDE, the server shows up under MCP Servers in the Cline panel (**to test**: expected to
show `splunk` connected with 23 tools).

Inside the cluster you can use the Splunk Web service URL instead of the Route. Do not use the
8089 endpoint from Cline unless the workspace trusts Splunk's certificate; turning off
certificate checks (`NODE_TLS_REJECT_UNAUTHORIZED=0`) affects every connection of the
extension host.

## Load sample data

See [`samples/network-troubleshooting/`](../../samples/network-troubleshooting/README.md):

```bash
oc apply -k samples/network-troubleshooting
oc wait --for=condition=complete job/netops-sample-load -n splunk --timeout=10m
```

## Known issues

- **`fsGroupChangePolicy: OnRootMismatch` is required.** With the default policy the kubelet
  adds group permissions to every file on each mount. After the first restart the embedded
  PostgreSQL that backs the KV store in Splunk 10.6 refuses to start ("data directory has
  invalid permissions", then "private key file has group or world access"), the KV store
  stays `failed` and the MCP app cannot create tokens. If you hit this on an existing
  instance, delete the StatefulSet and its PVCs and deploy again.
- Splunk Web shows a warning about an empty `allowedDomainList` for email alerts. It does not
  matter here.
- **Cline CLI: run one task at a time per user.** Several `cline` processes started in
  parallel in the same workspace (same `~/.cline/data`) hung at 100 to 200 % CPU without
  sending a single model request. One after another they work.
- **Dev Spaces stops idle workspaces** (`secondsOfInactivityBeforeIdling`, 1800 s here).
  Terminal sessions opened with `oc exec` do not count as activity, so a long headless test
  run is stopped after 30 minutes without IDE activity, and `/tmp` is lost. Write results to
  the home directory (persistent) and keep the IDE open, or split the run.
- **Large search results.** `splunk_run_query` returns up to 10,000 rows by default. A broad
  query over raw events can return more than 1 MB of text. Cline cuts tool results down
  before they reach the model, so the context does not overflow, but the model only sees
  part of the data. Lower the default row limit in the app's guardrails (Server settings,
  `default_row_limit`) if models tend to search raw events.

## Clean up

```bash
oc delete -k samples/network-troubleshooting --ignore-not-found
oc delete -k dev/splunk
oc delete pvc -n splunk --all   # if the namespace deletion is still pending
```

## Target environment

What a production setup needs, based on this test (to be confirmed with the Splunk owners):

- The Splunk MCP Server app (2.2.0 or later, Splunk 9.3 to 10.8) installed on the search head
  by the Splunk administrators. Splunk Cloud Platform 10.6 and later include it.
- Token authentication enabled, a dedicated role with `mcp_tool_execute` and only the indexes
  the use case needs, and encrypted MCP tokens per user or per service account, with an
  expiry date. Plan for the key pair expiry (90 days by default).
- A network path from the workspaces (Dev Spaces) to the Splunk Web port or the management
  port, and a certificate that the workspaces trust.
- The app's guardrails (allowed SPL commands, row limits, rate limits, timeouts) reviewed for
  the use case. Search results go to the model behind MaaS, so only send data that the model
  may process.
