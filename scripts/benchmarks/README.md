# Benchmark report

`evalhub-report.py` builds the results table for the GuideLLM benchmarks of stages 07 and 08.
For every completed Eval Hub job it reads the means from Eval Hub (requests and output tokens per
second) and queries the cluster monitoring for the measured window of the job: TTFT,
inter-token latency and request latency at P50 and P99 from the vLLM histograms, and the prefix
cache hit rate.

Read-only: it calls `oc whoami -t` and `oc get route`, and sends only HTTP GET requests to the
Eval Hub API and the Thanos Querier.

```bash
scripts/benchmarks/evalhub-report.py --save-jobs evalhub-jobs.json
scripts/benchmarks/evalhub-report.py --model gemma-4-31b-l40s     # L40S jobs only
scripts/benchmarks/evalhub-report.py --model gemma-4-31b          # H200 jobs only
scripts/benchmarks/evalhub-report.py --help                       # namespaces, CA file, offset
```

Models: each job carries its model name (`model.name`, filled in from `MODEL` by the stage 08
`submit` helper). The script queries the vLLM metrics with that name as the `model_name` label,
so jobs for `gemma-4-31b-l40s` (L40S) and `gemma-4-31b` (H200) each get the metrics of their own
model. Without `--model`, it reports all completed jobs. The H200 path is to test.

Needs: `oc` logged in as a user who may use the Eval Hub API in the benchmark namespace and read
the cluster monitoring (`cluster-monitoring-view`), and Python 3.9 or later (standard library
only). If the workstation does not trust the certificates of the routes, pass `--cacert`.

How the window is placed: Eval Hub sets `completed_at` about 5 seconds after GuideLLM stops
(`--offset`), and the measured part is `max_seconds` minus `warmup` of the job. Verified on the
development cluster on 16 December 2026.
