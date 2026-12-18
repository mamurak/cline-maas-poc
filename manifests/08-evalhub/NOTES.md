# Stage 08 notes: design, limits and results

Background for [README.md](README.md): design choices, the workloads, the tokenizer, the limits
of Eval Hub in OpenShift AI 3.5, the results on the development cluster and the sources.

## Design choices

Every request goes through the MaaS gateway with a MaaS API key, so the benchmark covers the
same path as Cline: gateway, Authorino, Limitador, endpoint picker, vLLM. Each Eval Hub job runs
as a Kubernetes Job in the benchmark namespace.

The procedure is built for an air-gapped cluster and keeps the moving parts to a minimum:

| Topic | How this stage handles it |
|---|---|
| Images | One extra image to mirror (GuideLLM). Eval Hub itself is part of the OpenShift AI release |
| Tokenizer | Five files copied out of a running model pod with `oc exec`, uploaded to S3, and downloaded by each job. No PVC, no helper pod |
| Database | SQLite inside the Eval Hub pod. No database server, Secret or NetworkPolicy |
| Provider image | Registered once through the API with the mirrored image by digest |
| Thinking | Stays on. P50 and P99 come from the vLLM metrics, which are valid with or without thinking |
| Results | One read-only script reads the Eval Hub jobs and the vLLM metrics and prints the comparison table |
| Models | One set of job templates for all models (`@MODEL@`, filled in by the `submit` helper). The report script takes the vLLM metrics of each job's model |

## Tokenizer

Both Gemma deployments use one tokenizer directory (`gemma-4-31b/`, in S3 or on the PVC).
Compared on Hugging Face (`RedHatAI/gemma-4-31B-it-FP8-dynamic` and
`RedHatAI/gemma-4-31B-it-FP8-block`, branch `main`, checked on 18 December 2026):

- `tokenizer.json`, `tokenizer_config.json`, `chat_template.jinja` and `generation_config.json`
  have the same hashes.
- `config.json` differs only in `quantization_config`, which tokenization does not use.

To test: the two ModelCar images carry the same files. Expected result: the same `sha256sum`
for the five files copied from a `gemma-4-31b-l40s` pod and a `gemma-4-31b` pod (or from both
copy Jobs).

`tokenizer-h200/` is a separate directory next to `tokenizer/`, not inside it: kustomize does
not accept a parent directory as a base. The plain GuideLLM Job for H200 uses a Component
(`guidellm-job/h200/model/`) so that the shared-prefix and no-prefix overlays share one model
patch.

## Workloads

| Workload | Prompt | Output | Purpose |
|---|---|---|---|
| Shared prefix | One of 80 system prompts of 6,000 tokens, plus 512 unique tokens | 128 tokens | Many users with long shared context, like Cline sessions with a large system prompt and repository context. Prefix-aware routing can keep each prefix on one replica. |
| No prefix | 4,096 unique tokens | 128 tokens | Control. Routing cannot reuse a cache. |

GuideLLM generates the text synthetically with the model's tokenizer. Requests set
`max_tokens` to the output length and `ignore_eos`, so every request returns exactly 128
tokens.

The 80 prefixes (480,000 tokens) exceed the KV cache of one L40S replica (about 330,000
tokens). One H200 replica probably holds more (to test, see
[stage 07 notes](../07-llmd-scaling/NOTES.md#to-test-on-the-target-hardware)). To raise the
number of prefixes, change `prefix_count` in the `data` value of
`runs/evalhub-shared-prefix.json` and in `DATA` of `guidellm-job/base/job.yaml`.

## Limits of Eval Hub in OpenShift AI 3.5

Verified against the source (see Sources) and on the development cluster:

- **Mean values only**, from the first benchmark of a job: one job per concurrency level, and
  the percentiles from vLLM.
- **No request options.** The adapter does not pass `request_formatter_kwargs` to GuideLLM.
  With a model that thinks by default (Gemma 4 in stage 04), all output tokens are reasoning
  tokens, and GuideLLM measures TTFT and ITL on answer tokens only, so `mean_ttft_ms` and
  `mean_itl_ms` read 0. Requests and tokens per second are valid; use the vLLM percentiles for
  latency. Switching thinking off on the model is not needed.
- **No ramp-up.** All requests of a job start at the same moment. The gateway gives each
  authorization check 200 ms and fails slower ones with HTTP 500 (stage 03, "Authorization
  under load"). On the development cluster, 16 simultaneous requests caused 7 to 8 failed
  requests at the start of a job, and 32 an error storm. Stay at 16 or below, or test more
  Authorino replicas first.
- **30 second limit per request.** Every model request goes through the job sidecar, whose
  HTTP client has a fixed 30 second timeout for the whole streamed response.
- `collections: []` does not remove the default collections; they are not used.

## Results on the development cluster

The comparison of the scheduler configurations, measured with the plain Job, is in the
[stage 07 notes](../07-llmd-scaling/NOTES.md#results-on-the-development-cluster).

The simplified procedure (SQLite, tokenizer through S3 on an ObjectBucketClaim, thinking on,
report script) ran on 16 December 2026 with a short job (shared prefix, concurrency 4, 60
seconds, `intelligent` configuration):

| Req/s | Out tok/s | TTFT P50 / P99 (ms) | ITL P50 / P99 (ms) | Latency P50 / P99 (s) | Failed requests |
|---|---|---|---|---|---|
| 0.41 | 55 | 3,750 / 4,975 | 38 / 1,025 | 8.2 / 14.8 | 0 |

- The init container downloaded the five tokenizer files (30 MB) in about one second.
- Eval Hub reported the job as completed 5 seconds after GuideLLM stopped; the report script
  uses this offset to place the measured window.
- Copying the files with `oc exec ... cat` over an unstable connection once produced an empty
  `config.json`: check the files before the upload, as shown in the README.

Earlier runs with PostgreSQL and the tokenizer on a PVC, concurrency 16, 120 seconds, thinking
on:

| Scheduler configuration | Requests/s | Output tok/s | Prompt tok/s | Mean TTFT, mean ITL |
|---|---|---|---|---|
| random | 0.29 | 39 | 2,012 | 0 (thinking, see above) |
| intelligent | 0.42 | 57 | 2,883 | 0 (thinking, see above) |

Both jobs had 7 to 8 failed requests at the start (no ramp-up), which lowers the means.

Other observations:

- Pulling the GuideLLM image took about 2 minutes on the first run on a node.
- GuideLLM keeps all requests, including failed ones, in memory until the end of the run.
  With a 4Gi limit, a run was killed (OOM) during an error storm with about 10,000 failed
  requests. The provider and the plain Job now have an 8Gi limit.
- On 18 December 2026, the report script with per-job model selection read the Eval Hub job
  list and reproduced the table above, and the vLLM pod label selector in the README (step 3) matched
  the two vLLM pods and not the scheduler pod.

## To test (H200 path)

| Test | Expected result |
|---|---|
| `tokenizer-h200/` on an H200-only cluster | The Job runs on an H200 node without pulling the ModelCar again and lists the five files under `gemma-4-31b/` |
| Same tokenizer files in both ModelCar images | Same `sha256sum` for the five files |
| Eval Hub jobs with `MODEL=gemma-4-31b` | Jobs complete; the report shows vLLM values for `gemma-4-31b` |
| `guidellm-job/h200/shared-prefix/` | The Job reaches `gemma-4-31b` through the gateway and writes a report to `benchmark-results` |

## Sources

- `red-hat-data-services/eval-hub`, branch `rhoai-3.5`, commits `99d1b7b` and `c76b59e`:
  `internal/eval_runtime_sidecar/proxy/http_client.go` (model proxy timeout, `ca_cert`),
  `internal/eval_hub/runtimes/k8s/job_builders.go` (S3 init container, no CA mount),
  `cmd/eval_runtime_init/main.go` (S3 download, required Secret keys, path-style URLs),
  `pkg/api/evaluations.go` (`test_data_ref` with `s3` or `pvc`).
- EvalHub CRD of OpenShift AI 3.5.2: `spec.database.type` is `sqlite` or `postgresql`; with
  SQLite, the operator configures an in-memory database (`evalhub-config` ConfigMap).
- `vllm-project/guidellm`, tag `v0.5.3`: `src/guidellm/__main__.py` (CLI options),
  `src/guidellm/data/deserializers/synthetic.py` (synthetic data needs a tokenizer).
- Hugging Face model repositories `RedHatAI/gemma-4-31B-it-FP8-dynamic` and
  `RedHatAI/gemma-4-31B-it-FP8-block`, branch `main`: tokenizer file hashes.
