# OpenShift AI 3.5 Models as a Service on an air-gapped OpenShift cluster

A reference implementation for running **Models as a Service (MaaS)** with Red Hat OpenShift AI
3.5 on an air-gapped OpenShift 4.22 cluster: self-hosted large language models behind one
OpenAI-compatible endpoint, with personal API keys, access per user group, token limits and
per-user usage data, used by a coding agent (Cline) in OpenShift Dev Spaces.

The content is generic and parameterised. Platform owners review it, replace the placeholders
with their own values and apply it stage by stage. Everything is written to be reviewable,
idempotent and free of secrets.

> This is a community reference, not an official Red Hat product or a supported configuration.
> Check the support status of each capability (some are Technology Preview) in the
> OpenShift AI 3.5 documentation before you rely on it.

## What it sets up

```text
   Developers (Cline in OpenShift Dev Spaces)          Benchmarks (GuideLLM via Eval Hub)
                   |  HTTPS, personal API key                        |
                   v                                                 v
   +------------------------------------------------------------------------------+
   |  MaaS gateway: Gateway API + Red Hat Connectivity Link (Kuadrant)             |
   |  API key authentication, subscriptions per group, token limits, routing       |
   +------------------------------------------------------------------------------+
          |                       |                              |
          v                       v                              v
   Gemma 4 31B (FP8)        gpt-oss-120b              optional: NeMo Guardrails
   llm-d + vLLM             llm-d + vLLM              (topic, optionally harm moderation)
          |
   usage logs -> LokiStack "usage" (S3)    metrics -> user workload monitoring
   identity: OpenShift OAuth with LDAP (Active Directory) and group sync
```

- **Self-service access:** users log in with their directory account and create, list and revoke
  their own API keys in the OpenShift AI dashboard. API keys are stored in PostgreSQL.
- **Subscriptions and token limits:** access per user group, with token limits per subscription
  and model (for example per minute and per day).
- **Models:** ModelCar images served by vLLM with llm-d intelligent inference scheduling, tool
  calling enabled for agent workloads.
- **Usage attribution:** MaaS usage logging to a LokiStack for per-user records, plus
  Prometheus metrics per subscription and model; export and an example showback calculation.
- **Auditability:** API key trail per user, administrative changes from the API audit log and
  per-user usage, forwarded to the LokiStack (optionally a SIEM) and exported with a read-only script.
- **Benchmarks:** GuideLLM through Eval Hub, round-robin baseline compared with llm-d scheduling
  (TTFT, TPOT, output tokens per second, P50 and P99).
- **Client:** Cline with the OpenAI Compatible provider, and an MCP tool server over Streamable
  HTTP.
- **Optional guardrails:** a guarded model variant in MaaS, served through NeMo Guardrails with a
  topic check that keeps conversations on code transformation, and optionally a harm check with
  Granite Guardian.

## Status

Every stage from an empty cluster to a working MaaS endpoint now has manifests and a README
(Purpose, Prerequisites, Apply, Verify, Troubleshooting), with the manual steps and the GitOps
variant. Not everything is tested:

- Stages 00, 01, 03 (Connectivity Link, database, telemetry) and the LokiStack part of 06 are
  derived from the development cluster and pass a server-side dry run there (with the
  exceptions named in the stage READMEs). They have not been
  applied from scratch on an empty cluster (to test).
- The LDAP identity provider and group sync (stage 02) are to test against a directory.
- The H200 directories of stages 04, 05, 07, 08 and 09 are not tested on H200 hardware.
- Not written yet: the runbooks for the acceptance criteria other than auditability, and a values
  file for the OpenShift AI GitOps chart.

| Stage | Directory | Content | Status |
| --- | --- | --- | --- |
| Mirroring | [`mirror/`](mirror/) | oc-mirror v2 ImageSetConfiguration with every operator, model and helper image | **drafted**, full mirror run to test |
| Prerequisite checks | [`scripts/prereq-check.sh`](scripts/README.md) | Read-only `oc` checks against the prerequisites | **tested on dev cluster** |
| 00 Operators | [`manifests/00-operators/`](manifests/00-operators/) | Operator subscriptions pinned to tested versions, catalog source as a parameter, GPU instances | **drafted**, server dry run on dev cluster |
| 01 OpenShift AI | [`manifests/01-rhoai/`](manifests/01-rhoai/) | User workload monitoring, DSCInitialization (optional tracing), DataScienceCluster with MaaS, dashboard configuration | **drafted**, server dry run on dev cluster |
| 02 Identity | [`manifests/02-identity/`](manifests/02-identity/) | LDAP identity provider, group sync CronJob, OpenShift AI dashboard access | dashboard access applied on dev cluster; LDAP and group sync **drafted**, to test |
| 03 Gateway and MaaS | [`manifests/03-gateway-maas/`](manifests/03-gateway-maas/) | Gateway with LoadBalancer, MetalLB or Route exposure; Connectivity Link with the Authorino steps; MaaS database; MaaS telemetry | gateway runs on dev cluster; other parts **drafted**, server dry run on dev cluster |
| 04 Models | [`manifests/04-models/`](manifests/04-models/) | LLMInferenceService and MaaSModelRef for H200, L40S and mixed clusters; optional models | **drafted**, L40S runs on dev cluster |
| 05 Subscriptions | [`manifests/05-subscriptions/`](manifests/05-subscriptions/) | Access policy, subscriptions and token limits per group | **drafted**, `l40s/` tested on dev cluster |
| 06 Usage logging | [`manifests/06-usage-logging/`](manifests/06-usage-logging/) | LokiStack and MaaS usage logging; forwarding of API key events and API audit events; console log view | LokiStack and usage logging **drafted**, server dry run on dev cluster; console view tested on dev cluster; audit forwarding to test |
| 07 Scaling | [`manifests/07-llmd-scaling/`](manifests/07-llmd-scaling/) | Endpoint picker configurations for H200 and L40S: random baseline and prefix-aware llm-d scheduling | **drafted**, L40S runs on dev cluster, H200 to test |
| 08 Eval Hub | [`manifests/08-evalhub/`](manifests/08-evalhub/) | Eval Hub with a mirrored GuideLLM provider, tokenizer for H200 or L40S, benchmark workloads, optional plain GuideLLM Job | **drafted**, L40S tested on dev cluster, H200 to test |
| 09 Guardrails (optional) | [`manifests/09-guardrails/`](manifests/09-guardrails/) | Guarded model variant behind NeMo Guardrails: topic moderation (H200 or L40S), optionally harm moderation with Granite Guardian (L40S) | topic L40S **tested on dev cluster**; topic H200 and harm moderation drafted, to test |
| Client | [`clients/cline/`](clients/cline/) | Dev Spaces instance with Open VSX options, Cline provider settings, gateway CA in Dev Spaces, MCP server configuration | **drafted**, used on dev cluster |
| Runbooks | [`docs/acceptance/`](docs/acceptance/) | One runbook and test procedure per acceptance criterion | [auditability](docs/acceptance/auditability.md) **drafted**, others not written |
| Audit evidence export | [`scripts/audit-evidence.py`](scripts/audit-evidence.py) | Read-only export of the API key trail, key events, usage per user and admin changes | **tested on dev cluster** |
| Benchmark report | [`scripts/benchmarks/`](scripts/benchmarks/) | Read-only report for the Eval Hub GuideLLM jobs, with P50 and P99 from the vLLM metrics | **tested on dev cluster** |
| Usage export and showback | [`scripts/showback/`](scripts/showback/) | Usage export from the MaaS usage logs and example showback per cost center, user and model (price per 1,000 tokens as parameter, worked example at 1 EUR) | **drafted**, export tested on dev cluster |
| Code transformation samples | [`samples/code-transformation/`](samples/code-transformation/) | Legacy PowerShell, netsh and Bash scripts to transform; Cline results for PS-1, SH-2 and SH-3 in [`transformed/`](samples/code-transformation/transformed/) | **drafted**, 3 of 10 transformed |
| Network troubleshooting samples | [`samples/network-troubleshooting/`](samples/network-troubleshooting/) | Synthetic network logs with planted incidents for an agent to investigate through the Splunk MCP Server | **drafted** |
| Splunk for development | [`dev/splunk/`](dev/splunk/) | Standalone Splunk with the Splunk MCP Server app on a development cluster, for testing only (not a stage) | **tested on dev cluster** |
| Development cluster reference | [`reference/dev-cluster/`](reference/dev-cluster/) | Inventory of a working development installation, mapped to the stages (not applied) | **exported** |

## Versions

| Component | Version |
| --- | --- |
| OpenShift Container Platform | 4.22 (hosted control planes, x86_64), air-gapped with oc-mirror v2 |
| Red Hat OpenShift AI | 3.5.2 |
| Red Hat AI Inference | 3.5.0 (vLLM 0.24.0) |
| Red Hat Connectivity Link | 1.4.4 |
| Loki Operator | stable-6.6 |
| OpenShift AI GitOps chart | `oci://registry.redhat.io/rhai/rhai-on-openshift-chart` v3.5 |
| GuideLLM provider for Eval Hub | `quay.io/evalhub/community-guidellm:v0.5.4` |

Models (Red Hat ModelCar images from `registry.redhat.io`):

| Model | Image | Accelerator |
| --- | --- | --- |
| Gemma 4 31B instruct, FP8-block | `rhai/modelcar-redhatai-gemma-4-31b-it-fp8-block:3.0` | 1x H200 |
| gpt-oss-120b | `rhai/modelcar-gpt-oss-120b-essential:3.0` | 1x H200 |
| Gemma 4 31B instruct, FP8-dynamic | `rhai/modelcar-redhatai-gemma-4-31b-it-fp8-dynamic:3.0` | 2x L40S per replica |
| gpt-oss-120b | `rhai/modelcar-gpt-oss-120b-essential:3.0` | 4x L40S |
| Granite Guardian 3.2 5B (optional, stage 09 harm moderation, not tested) | `rhai/modelcar-granite-guardian-3-2-5b:3.0`, by digest in the manifest | 1x L40S |

Optional, not validated by Red Hat: Inkling 2 Mini and Nemotron 3.5 Super VL 120B-A12B NVFP4,
each on 1x H200, with the model files in S3 and the upstream vLLM 0.35.0 image
(`docker.io/vllm/vllm-openai:v0.35.0`). See
[`inkling-2-mini/`](manifests/04-models/inkling-2-mini/README.md) and
[`nemotron-3-5-super-vl/`](manifests/04-models/nemotron-3-5-super-vl/README.md).

The manifests reference every image by digest; the tags above are for reading. The mirror list in
[`mirror/imageset-config.yaml`](mirror/imageset-config.yaml) contains all of them.

## Prerequisites (summary)

- OpenShift 4.22 with the images for OpenShift AI, the required operators and the model images
  mirrored, and the cluster configured to pull from the mirror.
- GPU nodes with the NVIDIA GPU Operator and Node Feature Discovery; cert-manager, Leader Worker
  Set, Connectivity Link 1.4.4, Cluster Observability, OpenTelemetry and Loki operators.
  OpenShift Service Mesh 3 available in the mirrored catalog; Service Mesh 2 not installed.
- A load balancer address for the gateway (for example MetalLB, if the platform has none), a DNS
  record and a TLS certificate for its hostname. Without a load balancer, stage 03 describes an
  alternative through the default router.
- User workload monitoring enabled.
- An LDAP directory (for example Active Directory) reachable over LDAPS, with groups for
  administrators and each consumer team.
- PostgreSQL 14 or later for the MaaS API key store, or the PoC PostgreSQL of stage 03 (Eval Hub
  uses SQLite by default; PostgreSQL is optional for it).
- S3-compatible object storage and block storage for the LokiStack.

[`scripts/prereq-check.sh`](scripts/README.md) verifies these with read-only commands.

## How to use it

1. Pick your hardware profile in [`docs/profiles.md`](docs/profiles.md). It lists the directory
   of each stage in apply order, the GPUs each one needs, and which directories replace each
   other.
2. Mirror the content ([`mirror/`](mirror/README.md)) and run the
   [prerequisite check](scripts/README.md).
3. Put your environment values (hostnames, groups, storage endpoints) in overlays in `local/`,
   which is ignored by git, or in a private repository. Never commit real values or secrets.
   [`docs/placeholders.md`](docs/placeholders.md) lists the placeholders and shows an overlay;
   `hack/check-placeholders.sh` finds the ones you missed.
4. For each stage, read its README, review the rendered manifests
   (`oc kustomize <dir>`), apply them (`oc apply -k <dir>`) or sync them with Argo CD
   ([`docs/gitops.md`](docs/gitops.md)), do the manual steps, and run the checks under Verify.
5. Configure the client: [`clients/cline/`](clients/cline/README.md).

## Conventions

| Item | Placeholder |
| --- | --- |
| Model namespace | `maas-models` |
| Groups and subscriptions | `admins`, `team-a`, `team-b`; OpenShift AI administrators `rhoai-admins` |
| Hostnames | `maas.example.com`, `*.example.com` |
| IP addresses | RFC 5737 documentation ranges |
| Other values | `<s3-endpoint>`, `<bucket-name>` and similar |

- Scripts that inspect a cluster use read-only `oc` commands only, plus read-only API queries
  with the caller's own token (for example the MaaS API key search).
- Secrets are provided as documented templates with placeholders.
- Anything not yet verified is marked "to test".

## Known constraints

- MaaS token limits apply to Chat Completions, Completions and Embeddings requests. Streamed
  responses are counted only when the client requests usage reporting
  (`stream_options.include_usage`).
- MaaS usage logging needs a LokiStack named `usage` in the MaaS monitoring namespace, created
  before usage logging is enabled.
- The NeMo Guardrails server in OpenShift AI 3.5 rejects streamed requests that carry tools
  (HTTP 422) and reports no token usage. Demonstrate guardrails with a plain chat client.
- In Cline, set the context window and maximum output tokens manually per model, and configure
  MCP servers with `"type": "streamableHttp"` explicitly.
- The L40S model configurations are not Red Hat validated configurations.
- The MaaS key store records no revocation time; maas-api logs it, with user names hashed. Forwarding
  these events and the API audit log needs the Red Hat OpenShift Logging operator, which is not a
  MaaS prerequisite (stage 06).

## Contributing

Read [CLAUDE.md](CLAUDE.md) first; it applies to people and to Claude Code alike. In short:

- Run `./hack/install-git-hooks.sh` once per clone and add the denylist you receive from the
  project lead. The hooks block commits that contain customer-specific terms.
- Use placeholders for every environment value. Customer-specific content never enters this
  repository.
- Verify behaviour against the `rhoai-3.5` branches of the upstream sources and name them.
