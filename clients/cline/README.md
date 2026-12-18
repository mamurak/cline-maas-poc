# Cline with Models as a Service

How to point Cline (VS Code extension and CLI) at the MaaS gateway with the **OpenAI Compatible**
provider, in an OpenShift Dev Spaces workspace.

| File | Content |
| --- | --- |
| [`providers.json.example`](providers.json.example) | Cline provider settings file for one MaaS model (Cline 4.1.22, CLI 3.0.76) |
| [`devspaces/checluster/`](devspaces/checluster/) | Minimal Dev Spaces instance (`base/`), with the internal Open VSX registry (`internal-openvsx/`) or an existing one (`external-openvsx/`) for air-gapped clusters |
| [`devspaces/gateway-ca-configmap.yaml`](devspaces/gateway-ca-configmap.yaml) | ConfigMap template that makes a private gateway CA trusted in every workspace |
| [`devspaces/devfile-ca-env.yaml`](devspaces/devfile-ca-env.yaml) | Optional devfile snippet: CA environment variables for tools other than the editor |

Status: **drafted**. The per-model base URL, the model IDs, tool calling and the MCP setup were
used with Cline in a Dev Spaces workspace on the development cluster (see the samples). Items
marked "to test" were not tried.

Versions used: Cline extension 4.1.22 and Cline CLI 3.0.76 (`@cline/cli`), Dev Spaces 3.31.5.

## Dev Spaces instance

Stage 00 (`devspaces/`) installs the Dev Spaces operator. The instance comes from this directory.
Dev Spaces allows one CheCluster per cluster: if `oc get checluster -A` shows one already, change
that one instead.

| Directory | Open VSX registry (extensions) | Use |
| --- | --- | --- |
| `devspaces/checluster/base/` | operator default (empty URL on Dev Spaces 3.31.5): no internet access needed, but no Cline extension | connected tests; install Cline from a VSIX file |
| `devspaces/checluster/internal-openvsx/` | internal Open VSX server and database in the Dev Spaces namespace, auto-update from open-vsx.org off | air-gapped, no Open VSX in the network (to test) |
| `devspaces/checluster/external-openvsx/` | `pluginRegistry.openVSXURL` set to an Open VSX registry in the network (placeholder `https://openvsx.example.com`) | air-gapped, an Open VSX registry exists (to test) |

```bash
oc get csv -n openshift-operators | grep devspacesoperator      # Succeeded (stage 00)
oc kustomize clients/cline/devspaces/checluster/internal-openvsx  # review
oc apply -k clients/cline/devspaces/checluster/internal-openvsx
oc get checluster devspaces -n openshift-devspaces -o jsonpath='{.status.chePhase}{" "}{.status.cheURL}{"\n"}'
# expected: Active https://devspaces.<apps domain>
```

The CheCluster of all three variants passes a server-side dry run against the CheCluster CRD of
Dev Spaces 3.31.5 on the development cluster, run in the existing Dev Spaces namespace. A plain
`oc apply -k ... --dry-run=server` rejects the CheCluster with "namespaces openshift-devspaces not
found", because a dry run does not create the Namespace of the same apply; a real apply creates
the Namespace first and works in one step. The development cluster's own instance has the defaults of `base/`
(it runs in `openshift-operators`; this directory uses `openshift-devspaces`). The Dev Spaces
namespace is the namespace of the CheCluster: use it for the CA ConfigMap below.

## What to enter

| Field | Value |
| --- | --- |
| API Provider | OpenAI Compatible (provider id `openai-compatible`; `openai` is an alias of it) |
| Base URL | `https://maas.example.com/maas-models/<model>/v1` (one base URL per model, see below) |
| API Key | your personal MaaS API key |
| Model ID | the MaaS model name, for example `gemma-4-31b` (table below) |
| Context Window Size | the model's `--max-model-len` (table below) |
| Max Output Tokens | the recommendation in the table below |
| Supports Images | only where the table says yes |

Replace `maas.example.com` with your gateway hostname (stage 03).

**API key.** Create it in the OpenShift AI dashboard (or with your OpenShift token against
`https://maas.example.com/maas-api/v1/api-keys`, see stage 05). A key is bound to one subscription
when it is created and keeps the groups you had then; after a group change, create a new key.
Keep the key out of files in the repository and out of shell history (see the CLI section).

## Base URL: one per model

The gateway routes by path. The HTTPRoute that the OpenShift AI controller creates for a model
has, among others (read on the development cluster, OpenShift AI 3.5.2):

| Path | Model ID in the body | Result |
| --- | --- | --- |
| `/maas-models/<model>/v1/chat/completions` (also `completions`, `responses`, `messages`) | `<model>` | routed to the model (HTTP 200) |
| `/v1/chat/completions` (and the others) | `publishers/maas-models/models/<model>` | routed by the header `X-Gateway-Model-Name`, which the gateway derives from `model` (HTTP 200) |
| `/v1/chat/completions` | `<model>` | HTTP 404 |

So there are two ways to configure Cline:

1. **Recommended: per-model base URL** `https://maas.example.com/maas-models/<model>/v1` with the
   short model ID `<model>`. This is what the samples used with Cline on the development cluster.
   The model ID is the same name you see in the manifests, the subscriptions and the usage logs.
   In Cline you change the context window and maximum output per model anyway, so a base URL
   per model costs little.
2. **Single base URL** `https://maas.example.com/v1` with the fully qualified model ID
   `publishers/maas-models/models/<model>`, as `GET https://maas.example.com/v1/models` lists it.
   Verified with curl on the development cluster; **to test in Cline**. The guarded models of
   stage 09 are matched on their short name (`X-Gateway-Model-Name: gemma-4-31b-l40s-guarded`
   in their HTTPRoute), so their ID may differ in this form: to test.

To test: Cline's model list. With the per-model base URL, `GET .../maas-models/<model>/v1/models`
is forwarded to the vLLM pod (catch-all rule with a URL rewrite to `/`). Expected: one entry with
the short model name.

## Settings per model

Context window = `--max-model-len` in the model's manifest. Cline needs it to decide when to
shorten the conversation; a larger value than the server's makes requests fail once the
conversation grows. vLLM rejects a request when the prompt plus `max_tokens` exceeds
`--max-model-len` (to test with each model: HTTP 400 with "maximum context length").

| Model ID | Manifest | Context window | Max output tokens | Images | Notes |
| --- | --- | --- | --- | --- | --- |
| `gemma-4-31b` | `04-models/h200/`, `h200-l40s/` | 131072 | 32768 | no (`--language-model-only`) | thinking on by default; tool parser `gemma4` |
| `gemma-4-31b-l40s` | `04-models/l40s/gemma-4-31b/`, `h200-l40s/` | 65536 | 16384 | no (`--language-model-only`) | as above; not validated by Red Hat |
| `gpt-oss-120b` | `04-models/h200/` | 131072 | 32768 | no (text only) | always reasons (harmony format); tool parser `openai`, reasoning parser `openai_gptoss` |
| `gpt-oss-120b-l40s` | `04-models/l40s/gpt-oss-120b/` | 131072 | 32768 | no (text only) | as above; not validated, to test |
| `inkling-2-mini` (optional) | `04-models/inkling-2-mini/` | 262144 | 32768 | yes (to test) | reasoning on by default, long reasoning loops reported; tool parser `inkling`; `tool_choice: required` falls back to `auto`; not validated |
| `nemotron-3-5-super-vl` (optional) | `04-models/nemotron-3-5-super-vl/` | 262144 | 32768 | yes, one image per request (to test) | reasoning on by default; tool parser `qwen3_coder`; not validated |
| `gemma-4-31b-guarded`, `gemma-4-31b-l40s-guarded`, `gemma-4-31b-l40s-guarded-harm` (optional) | `09-guardrails/` | as the model behind it | 4096 or less | no | **not for agent tasks**, see below |

Why these output limits:

- **Reasoning counts against `max_tokens`.** All models above reason before they answer, and the
  reasoning tokens are part of the output budget. On the development cluster a 512-token budget
  was used up by Gemma's reasoning before any answer (stage 04). An agent step that writes a
  whole file needs reasoning plus the file, so the budget must be generous: 16384 at least.
- **The output budget is taken from the context window.** About a quarter of the window keeps
  room for Cline's system prompt and tool definitions, the files it reads and the conversation:
  32768 of 131072, 16384 of 65536.
- **The 256k models** could take more, but Inkling's model card reports long reasoning loops.
  32768 caps a runaway step; raise it to 65536 if long outputs are cut off.
- **Token limits.** Each request counts prompt plus completion against the subscription's limit
  (stage 05). A higher maximum output does not cost tokens by itself; only generated tokens
  count.

Thinking for Gemma 4 is on by default on the server (`--default-chat-template-kwargs`). Cline
has no field for `chat_template_kwargs`; to test whether Cline's reasoning setting for the
OpenAI Compatible provider sends `reasoning_effort`, which vLLM maps for Gemma 4 (`"none"`
turns thinking off, see the manifest comment).

**Guarded models (stage 09).** The NeMo Guardrails server in OpenShift AI 3.5 rejects streamed
requests with tools (HTTP 422), cuts every request after 30 seconds and reports no token usage.
Cline streams and sends tools, so agent tasks fail. Demonstrate guardrails with curl or a plain
chat client instead (see the stage 09 README).

## Cline extension (VS Code in Dev Spaces)

Open the Cline panel, then the settings (gear icon), choose **OpenAI Compatible** and fill in the
fields from [What to enter](#what-to-enter). Under **Model Configuration**, clear "Use default"
(the label differs between versions) and set Supports Images, Context Window Size and Max Output
Tokens. Prices can stay at 0.

Where the values are stored (Cline 4.1.22, source: `cline/cline`, tag `v4.1.22`,
`sdk/packages/shared/src/storage/paths.ts` and
`sdk/packages/core/src/services/llms/provider-settings.ts`):

- The provider settings are in `~/.cline/data/settings/providers.json`, shared by the extension
  and the CLI. The file holds the API key in clear text with mode `0600`. In Dev Spaces with
  `spec.devEnvironments.persistUserHome.enabled` it lives on the user's persistent volume.
- The fields are UI settings of Cline, not VS Code settings: there are no `settings.json` keys for
  the provider, base URL, key or limits.
- The schema of `providers.json` (`baseUrl`, `apiKey`, `model`, `contextWindow`, `maxTokens`,
  `headers`, `capabilities`) is an internal file format and may change between Cline versions.
  [`providers.json.example`](providers.json.example) shows it for one model, for reference and
  for preparing workspaces. To use it, copy it to `~/.cline/data/settings/providers.json`
  (`chmod 600`), replace the hostname and `CHANGE-ME-personal-maas-api-key`, and adjust model,
  base URL, `contextWindow` and `maxTokens` from the table. Never commit the filled-in file. To
  test: the extension shows values edited in the file while it was stopped; Supports Images maps
  to `"capabilities": ["vision"]`.
- With the per-model base URL, the `openai-compatible` entry holds one model at a time. To test:
  separate models for Plan and Act mode (Cline setting "Use different models for Plan and Act")
  with this provider; with a single base URL only the model ID would differ.

## Cline CLI

The CLI reads the same `providers.json`. Set the provider once without putting the key on the
command line history:

```bash
read -rs MAAS_API_KEY        # paste the key, it is not echoed
cline auth -p openai-compatible -k "$MAAS_API_KEY" -m gemma-4-31b \
  -b https://maas.example.com/maas-models/gemma-4-31b/v1
unset MAAS_API_KEY
```

`cline auth` sets provider, key, model and base URL, not the context window or maximum output.
Set those in the extension, or in `providers.json` (`contextWindow`, `maxTokens`).

Run a task headless, as the samples do (base URL and key come from the settings; do not pass
`-k` here, it overwrites the saved key):

```bash
cline -P openai-compatible -m gemma-4-31b --json --retries 5 \
  -c /projects/<repository>/samples/code-transformation "$(cat prompt.txt)"
```

The samples use both `-P openai` and `-P openai-compatible`; both select the same provider
(`openai` is mapped to `openai-compatible`, source: `cline/cline`, tag `v4.1.22`,
`sdk/packages/llms/src/providers/ids.ts`). See
[`samples/code-transformation/transformed/prompts/`](../../samples/code-transformation/transformed/prompts/README.md)
and [`samples/network-troubleshooting/run-cline-scenarios.sh`](../../samples/network-troubleshooting/run-cline-scenarios.sh).

Run one CLI task at a time per user: parallel `cline` processes on the same `~/.cline` hung on
the development cluster.

## Token limits and HTTP 429

- **Usage reporting in streams.** MaaS counts a streamed response only when the client asks for
  usage (`stream_options.include_usage`). Cline 4.1.22 creates its OpenAI Compatible client with
  `includeUsage: true` (source: `cline/cline`, tag `v4.1.22`,
  `sdk/packages/llms/src/providers/vendors/openai-compatible.ts`), which makes the AI SDK send
  `stream_options: {"include_usage": true}`. Consistent with this, a Cline task on the
  development cluster ran into the token limit (SH-3 in the code transformation samples). To
  test: the MaaS usage log shows non-zero `tokens_total` for Cline requests.
- **HTTP 429.** When a user is over the limit, the gateway answers HTTP 429 until the window
  ends. Cline 4.1.22 classifies 429 as retryable (`sdk/packages/llms/src/providers/error-classification.ts`),
  and the CLI's `--retries` caps the attempts. Once the retries are used up the task stops;
  that is how the SH-3 task was interrupted and had to be restarted. To test: retry timing
  against a per-minute limit. A 24-hour limit cannot be waited out.
- **Size the limits for agents.** One agent request can carry tens of thousands of prompt
  tokens. With 200,000 tokens per minute (the `team-b` example in stage 05) a user gets only a
  few agent steps per minute. Tokens are counted when a response completes, so a user can go
  over a limit by one request.

## Trust a private gateway CA in Dev Spaces

If the gateway certificate (stage 03) comes from a private CA, the workspaces must trust it.
Never turn off certificate checks (`NODE_TLS_REJECT_UNAUTHORIZED=0`): it affects every
connection of the extension host.

**How it works** (verified read-only on the development cluster, Dev Spaces 3.31.5, and in the
sources):

1. The Dev Spaces operator merges all ConfigMaps in its namespace that carry the labels
   `app.kubernetes.io/component=ca-bundle` and `app.kubernetes.io/part-of=che.eclipse.org` into
   the ConfigMap `ca-certs-merged`. One of them, `ca-certs`, is filled by OpenShift with the
   cluster's trusted CA bundle (label `config.openshift.io/inject-trusted-cabundle`). Source:
   `eclipse-che/che-operator`, branch `main` (commit `15cadd30`), `pkg/deploy/tls/certificates.go`
   (`syncCheCABundleCerts`).
2. The DevWorkspace operator mounts that bundle into every workspace container as
   `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`, the system CA file of RHEL-based images.
   Observed on the development cluster: ConfigMap `ca-certs-merged` with key
   `tls-ca-bundle.pem`, annotations `controller.devfile.io/mount-as: subpath` and
   `mount-path: /etc/pki/ca-trust/extracted/pem`, and the mount in a running workspace pod. With
   `spec.devEnvironments.trustedCerts.disableWorkspaceCaBundleMount: true` it goes to
   `/public-certs` instead.
3. Node.js does not read the system CA file by default. The che-code launcher concatenates
   `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem` (and, deprecated, the files in
   `/public-certs`) into `/tmp/node-extra-certificates/ca.crt` and sets `NODE_EXTRA_CA_CERTS` to
   it before it starts the editor, unless `NODE_EXTRA_CA_CERTS` is already set. The extension
   host, and with it Cline, inherits the variable. Source: `che-incubator/che-code`, branch
   `main` (commit `3f3a32b6`), `launcher/src/node-extra-certificate.ts` and
   `launcher/src/vscode-launcher.ts`.

**Steps** (platform owners):

```bash
oc get checluster -A          # the namespace of the CheCluster is the Dev Spaces namespace
# Fill in the CA (PEM) and the namespace in the template, then:
oc apply -f clients/cline/devspaces/gateway-ca-configmap.yaml
oc get configmap ca-certs-merged -n <devspaces-namespace>    # read-only check
```

Users then restart their workspaces: the bundle is mounted when a workspace starts.

Alternative: add the CA to the cluster-wide trusted CA bundle (`proxy/cluster`,
`spec.trustedCA`). OpenShift injects it into `ca-certs` and into other trusted CA bundles, for
example OpenShift AI's `odh-trusted-ca-bundle`. Choose this if other components must trust the
gateway too.

**Check in a workspace terminal** (to test with a private CA):

```bash
echo "$NODE_EXTRA_CA_CERTS"     # expected: /tmp/node-extra-certificates/ca.crt (to test in terminals)
curl -sS https://maas.example.com/maas-api/health          # expected: {"status":"healthy"}
openssl s_client -connect maas.example.com:443 -servername maas.example.com </dev/null 2>/dev/null \
  | grep 'Verify return code'   # expected: 0 (ok)
```

Tools that do not use the system CA file or `NODE_EXTRA_CA_CERTS` (for example Python
`requests`, which uses its own `certifi` bundle) need an environment variable;
[`devspaces/devfile-ca-env.yaml`](devspaces/devfile-ca-env.yaml) sets the usual ones. To test:
the Cline CLI started from a workspace terminal trusts the CA without the snippet (expected,
because terminals inherit the editor's environment).

## Installing Cline in an air-gapped workspace

The Cline extension comes from an Open VSX registry and the CLI from the npm registry, neither
of which is reachable from an air-gapped cluster. Options (to test):

- Dev Spaces' internal Open VSX registry (`devspaces/checluster/internal-openvsx/`) with the
  Cline extension (ID `saoudrizwan.claude-dev`) published to it. Download the VSIX outside the
  network, then publish it with the Open VSX CLI (`ovsx`) and the publisher token that the
  operator writes into the Secret `openvsx-credentials` (key `openvsx-publisher-token`) in the
  Dev Spaces namespace. Expected: Cline appears in the editor's extension search.
- An Open VSX registry in the network that has the extension (`devspaces/checluster/external-openvsx/`).
- The VSIX file on a share, installed per workspace with "Extensions: Install from VSIX". Works
  with `base/`.
- The CLI (`@cline/cli`, Node.js 22 or later) from an internal npm mirror, or a custom workspace
  image with Cline preinstalled (mirror that image too).

## MCP servers

Cline connects to remote MCP servers over Streamable HTTP. Set the transport explicitly to
`"type": "streamableHttp"` (a known constraint of this setup, see the root README).
`cline mcp add ... --transport streamableHttp` writes it into `~/.cline/data/settings/cline_mcp_settings.json`. The tested
setup with the Splunk MCP Server, including the resulting file and the tool names Cline shows,
is in [`dev/splunk/README.md`](../../dev/splunk/README.md#connect-cline). An MCP server with a
private CA needs the same CA trust as the gateway.
