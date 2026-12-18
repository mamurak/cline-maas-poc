# Stage 08: Eval Hub and GuideLLM benchmarks

Load tests for the models behind the MaaS gateway, used by the scaling use case (stage 07).
GuideLLM runs as Eval Hub jobs (OpenShift AI, TrustyAI component), started through the Eval Hub
REST API, and every request goes through the MaaS gateway with a MaaS API key: the same path as
Cline.

**Status:** drafted. The L40S path (`gemma-4-31b-l40s`) runs on the development cluster. The
H200 path (`gemma-4-31b`) is drafted, not tested on H200 hardware (to test).

## Directories

| Directory | Content | GPU need | Status |
|---|---|---|---|
| `namespace/` | Namespace `maas-benchmarks` | none | drafted, runs on the development cluster |
| `evalhub/` | EvalHub instance with SQLite; Secret template for the MaaS API key | none | drafted, runs on the development cluster |
| `evalhub-postgresql/` | The same EvalHub with PostgreSQL, for a job history that survives restarts | none | drafted, ran on the development cluster before the switch to SQLite |
| `test-data-s3/` | Secret template for the S3 bucket with the tokenizer | none | drafted, runs on the development cluster |
| `tokenizer/` | Alternative without S3: PVC and a Job that copies the tokenizer from the L40S ModelCar (FP8-dynamic) | none; runs on an L40S node, where the image is cached (100m CPU, 128 MiB) | drafted, ran on the development cluster |
| `tokenizer-h200/` | The same for an H200-only cluster: FP8-block ModelCar of `gemma-4-31b`, H200 node | none; runs on an H200 node (100m CPU, 128 MiB) | drafted, to test |
| `runs/` | Eval Hub API requests: provider with the mirrored image; job templates for both workloads, for any model (`@MODEL@`) | none; each job requests 2 CPUs and 4 GiB (limits 4 CPUs, 8 GiB) | drafted, runs on the development cluster (L40S) |
| `guidellm-job/base/`, `guidellm-job/no-prefix/` | Optional plain GuideLLM Job without Eval Hub (full report, ramp-up, thinking off), against `gemma-4-31b-l40s` | none; 2 CPUs, 4 GiB (limits 4 CPUs, 8 GiB) | drafted, ran on the development cluster |
| `guidellm-job/h200/shared-prefix/`, `guidellm-job/h200/no-prefix/` | The same against `gemma-4-31b`; `guidellm-job/h200/model/` is the shared Component that switches the model | none | drafted, to test |

The benchmark jobs need no GPU. The model under test needs its GPUs from stage 07: 4x L40S
(`07-llmd-scaling/l40s/*`) or 3x H200 (`07-llmd-scaling/h200/*`, including `gpt-oss-120b`).

The report script is [`scripts/benchmarks/evalhub-report.py`](../../scripts/benchmarks/).

## Prerequisites

- Stages 03 to 05: the MaaS gateway, the model and a subscription for the benchmark user with
  token limits high enough for a load test (stage 05). 16 concurrent requests with the
  shared-prefix workload send about 40 requests per minute of 6,500 input tokens each. For the
  scaling comparison, deploy the model through the stage 07 overlay of your hardware.
- DataScienceCluster: `spec.components.trustyai.managementState: Managed`.
- Mirrored image:
  `quay.io/evalhub/community-guidellm@sha256:f5b0eef6f2b46ff02feadc0cd2d69a85ff7d42bd40a0c83b7620a7b9772cab7f`
  (tag v0.5.4, contains GuideLLM 0.5.3, 3.7 GB).
- An S3 bucket (or a prefix in an existing bucket) with an access key that may read and write
  it. The bucket of the usage logging stack works if a separate prefix is used.
- On the workstation: `oc`, `python3`, and `curl` 7.75 or later (for `--aws-sigv4`).
- The user who runs the benchmarks is an administrator of `maas-benchmarks` and may read the
  cluster monitoring (`cluster-monitoring-view`).
- No other load on the model during the runs.

Check (read-only):

```bash
oc get datasciencecluster -o jsonpath='{.items[0].spec.components.trustyai.managementState}{"\n"}'
oc get crd evalhubs.trustyai.opendatahub.io
oc get llminferenceservice -n maas-models
curl --version | head -1
```

## Placeholders

| Placeholder | File | Meaning |
|---|---|---|
| `maas.example.com` | `runs/evalhub-*.json` (`model.url`), `guidellm-job/base/job.yaml` and `guidellm-job/h200/model/kustomization.yaml` (`TARGET`) | Host name of the MaaS gateway |
| `<provider-id>` | `runs/evalhub-*.json` | ID that Eval Hub returns when you register the provider (Apply, step 4) |
| `<bucket>` | `runs/evalhub-*.json`, upload commands in step 3 | S3 bucket for the tokenizer |
| `gemma-4-31b/` | `runs/evalhub-*.json` (`test_data_ref`), `tokenizer/`, `guidellm-job/base/job.yaml` (`--processor`) | Tokenizer directory in S3 or on the PVC. Shared by both Gemma deployments; another model family needs its own directory |
| `<s3-endpoint>`, `<region>`, `<access-key-id>`, `<secret-access-key>` | `test-data-s3/secret-template.yaml`, upload commands in step 3 | S3 endpoint and credentials. `<region>` can be any value if the storage ignores regions |
| `<maas-api-key>`, `<PEM certificate, optional>` | `evalhub/api-key-secret-template.yaml` | MaaS API key of the benchmark user; CA of the gateway certificate if it is not public |
| `<password>`, `<postgres-host>` | `evalhub/db-secret-template.yaml` | Only for `evalhub-postgresql/` |
| `@MODEL@`, `@PICKER@`, `@RATE@` | `runs/evalhub-*.json` | Filled in per job by the `submit` helper (step 6). Do not edit them by hand |
| `MODEL` | `submit` helper (step 6), `guidellm-job/*` | Model name: `gemma-4-31b-l40s` (L40S) or `gemma-4-31b` (H200) |
| `NVIDIA-L40S`, `NVIDIA-H200` | `tokenizer/copy-job.yaml`, `tokenizer-h200/` | Value of the `nvidia.com/gpu.product` node label (check with `oc get nodes -L nvidia.com/gpu.product`) |

## Apply

Steps 1 and the PVC alternative can be managed with GitOps. The Secrets (step 2 and 3), the
provider registration (step 4) and the job submission (step 6) stay manual: they contain
credentials or go through the Eval Hub API. The tokenizer copy Job and the plain GuideLLM Job
are one-off Jobs; apply them by hand.

1. **Namespace and Eval Hub:**

   ```bash
   oc apply -k manifests/08-evalhub/namespace
   oc apply -k manifests/08-evalhub/evalhub
   oc get evalhub -n maas-benchmarks evalhub          # phase Ready
   oc get route -n maas-benchmarks evalhub
   ```

   With SQLite, the job history and the registered provider live in the memory of the Eval Hub
   pod. If the pod restarts, register the provider again (step 4); results of earlier jobs are
   gone, so save the job list after the runs (step 7). For a durable history, apply
   `evalhub-postgresql/` instead, with a database `evalhub` and the Secret from
   [`evalhub/db-secret-template.yaml`](evalhub/db-secret-template.yaml). If the PostgreSQL
   namespace restricts ingress with NetworkPolicies, allow TCP 5432 from `maas-benchmarks`.

2. **MaaS API key.** Create a key for the benchmark user (OpenShift AI dashboard or MaaS API),
   then the Secret `maas-api-key` as described in
   [`evalhub/api-key-secret-template.yaml`](evalhub/api-key-secret-template.yaml). If the
   gateway certificate is not signed by a public CA, add `ca_cert`.

3. **Tokenizer through S3.** GuideLLM builds prompts with exact token counts and needs the
   model's tokenizer; the cluster cannot download it. The running model pods have it under
   `/mnt/models`. Copy the five files from a vLLM pod of the model to the workstation
   (read-only for the pod). Both Gemma deployments have the same tokenizer files (see
   [NOTES.md](NOTES.md#tokenizer)), so either model works:

   ```bash
   MODEL=gemma-4-31b-l40s          # or gemma-4-31b on H200
   POD=$(oc get pods -n maas-models -l app.kubernetes.io/name=$MODEL,kserve.io/component=workload \
     -o jsonpath='{.items[0].metadata.name}')          # a vLLM pod, not the scheduler
   mkdir -p tokenizer
   for f in tokenizer.json tokenizer_config.json config.json chat_template.jinja generation_config.json; do
     oc exec -n maas-models "$POD" -c main -- cat "/mnt/models/$f" > "tokenizer/$f"
   done
   ls -l tokenizer          # five files, none empty (tokenizer.json is about 32 MB)
   python3 -c 'import json; [json.load(open(f"tokenizer/{f}")) for f in ("tokenizer.json", "tokenizer_config.json", "config.json")]; print("ok")'
   ```

   If a file is empty or the JSON check fails, the `oc exec` stream was cut: copy that file
   again. Then upload the files to `s3://<bucket>/gemma-4-31b/`:

   ```bash
   S3=https://<s3-endpoint>; BUCKET=<bucket>; REGION=<region>
   read -r AK; read -rs SK          # access key ID, then the secret key (not echoed)
   for f in tokenizer/*; do
     curl -sS --fail -o /dev/null -w "%{http_code} $f\n" --aws-sigv4 "aws:amz:$REGION:s3" \
       --user "$AK:$SK" -T "$f" "$S3/$BUCKET/gemma-4-31b/$(basename "$f")"
   done
   ```

   Expected: `200` for each file. Add `--cacert <ca.pem>` if the workstation does not trust the
   S3 certificate. Then create the Secret `test-data-s3` with the same credentials, as described
   in [`test-data-s3/secret-template.yaml`](test-data-s3/secret-template.yaml), and `unset AK SK`.

   The init container of each Eval Hub job trusts only public CAs. If the S3 endpoint uses a
   certificate from a private CA, the jobs fail in the init container with a certificate error
   (to test on the target cluster). Use an `http://` endpoint inside the cluster if the storage
   offers one, or the PVC alternative below.

4. **Register the GuideLLM provider.** The built-in `guidellm` provider references its image by
   tag (`v0.5.0`). Tag references do not resolve through an ImageDigestMirrorSet, and the release
   mirrored here is v0.5.4. Register a provider with the mirrored image by digest; the server
   assigns its ID:

   ```bash
   EH=https://$(oc get route -n maas-benchmarks evalhub -o jsonpath='{.spec.host}')
   TOKEN=$(oc whoami -t)
   curl -sS -X POST "$EH/api/v1/evaluations/providers" \
     -H "Authorization: Bearer $TOKEN" -H "X-Tenant: maas-benchmarks" \
     -H 'Content-Type: application/json' \
     --data @manifests/08-evalhub/runs/provider-guidellm-mirror.json
   ```

   Note `resource.id` in the answer (`<provider-id>`). In OpenShift AI 3.5, a provider ConfigMap
   is mounted into the server but not loaded, so use the API. The provider requests 2 CPUs and
   4 GiB memory per job (limits 4 CPUs and 8 GiB) and no GPU.

5. **Job templates.** Copy [`runs/evalhub-shared-prefix.json`](runs/evalhub-shared-prefix.json)
   and [`runs/evalhub-no-prefix.json`](runs/evalhub-no-prefix.json) to a working directory and
   set the gateway host name in `model.url`, `<provider-id>` and `<bucket>`. The templates work
   for every model: `@MODEL@`, `@PICKER@` and `@RATE@` are filled in per job by the helper in
   step 6.

6. **Run the benchmarks.** Helpers, in the shell that runs the jobs, in the working directory
   with the templates:

   ```bash
   EH=https://$(oc get route -n maas-benchmarks evalhub -o jsonpath='{.spec.host}')
   TOKEN=$(oc whoami -t)
   MODEL=gemma-4-31b-l40s          # or gemma-4-31b on H200
   render() {          # render <workload> <picker> <concurrency>: print the job request for $MODEL
     [ -n "$MODEL" ] || { echo "set MODEL first" >&2; return 1; }
     sed -e "s/@MODEL@/$MODEL/g" -e "s/@PICKER@/$2/g" -e "s/@RATE@/$3/g" "evalhub-$1.json"
   }
   submit() {          # submit <workload> <picker> <concurrency>: start one job, wait until it ends
     local req resp id state
     req=$(render "$@") || return 1
     resp=$(printf '%s' "$req" \
       | curl -sS -X POST "$EH/api/v1/evaluations/jobs" -H "Authorization: Bearer $TOKEN" \
           -H "X-Tenant: maas-benchmarks" -H 'Content-Type: application/json' --data @-)
     id=$(printf '%s' "$resp" | python3 -c 'import sys, json; print(json.load(sys.stdin)["resource"]["id"])' 2>/dev/null) \
       || { echo "rejected: $resp"; return 1; }
     echo "job $id: $MODEL $1 $2 $3"
     while sleep 15; do
       state=$(curl -sS "$EH/api/v1/evaluations/jobs/$id" -H "Authorization: Bearer $TOKEN" \
         -H "X-Tenant: maas-benchmarks" | python3 -c 'import sys, json; print(json.load(sys.stdin)["status"]["state"])')
       case "$state" in completed|failed|cancelled) echo "job $id: $state"; break;; esac
     done
   }
   ```

   Run one job at a time: parallel jobs would load the model together and spoil each other's
   results. Per endpoint picker configuration (stage 07), for example:

   ```bash
   submit shared-prefix random 16          # warm-up after the switch, not counted
   submit shared-prefix random 4
   submit shared-prefix random 8
   submit shared-prefix random 16
   submit no-prefix random 16              # control
   ```

   Then switch the endpoint picker (stage 07) and run the same list with `intelligent`. Each job
   takes about 3 minutes (120 seconds of load, of which the first 20 are warm-up, plus start-up).
   The first job on a node also pulls the GuideLLM image, a few minutes more. Stay at 16
   concurrent requests or below: Eval Hub starts all requests of a job at once (see
   Troubleshooting).

7. **Results:**

   ```bash
   scripts/benchmarks/evalhub-report.py --save-jobs evalhub-jobs.json
   scripts/benchmarks/evalhub-report.py --model gemma-4-31b          # one model only
   ```

   The script prints one line per completed job: requests and output tokens per second from
   Eval Hub, and TTFT, inter-token latency (TPOT) and request latency at P50 and P99, plus the
   prefix cache hit rate, from the vLLM metrics of the job's model over the measured window of
   the job. It only reads (Eval Hub job list, Thanos Querier). Keep `evalhub-jobs.json` and the
   table as evidence.

   The vLLM percentiles start when a request reaches a replica, so they exclude the gateway and
   the endpoint picker, which are the same for both configurations. vLLM counts reasoning
   tokens, so the values are valid with thinking on.

### Alternative without S3: tokenizer on a PVC

Without a usable S3 endpoint, put the tokenizer on a PVC and replace `test_data_ref` in both
templates with `{"pvc": {"claim_name": "tokenizers", "sub_path": "gemma-4-31b"}}`. The
directory creates the PVC and a Job that copies the files from the ModelCar image on a GPU node,
where the image is already cached (it needs 100m CPU and 128 MiB there, no GPU). Use
[`tokenizer/`](tokenizer/) on a cluster with the L40S model, or
[`tokenizer-h200/`](tokenizer-h200/) on a cluster with H200 GPUs only. Both write to
`gemma-4-31b/` and create the same Job name, so apply only one:

```bash
oc apply -k manifests/08-evalhub/tokenizer          # or tokenizer-h200
oc wait -n maas-benchmarks --for=condition=Complete job/copy-tokenizer-gemma-4-31b --timeout=15m
```

The PVC is ReadWriteOnce, so only one job can mount it at a time.

### Optional: plain GuideLLM Job

[`guidellm-job/`](guidellm-job/) runs GuideLLM as a plain Job, without Eval Hub: all concurrency
levels in one run, the full GuideLLM report with percentiles, a ramp-up, and thinking off per
request. It needs the tokenizer on the PVC (alternative above) and the `backend-kwargs` key in
`maas-api-key`. Set `TARGET` to your gateway host name: in
[`guidellm-job/base/job.yaml`](guidellm-job/base/job.yaml) for `gemma-4-31b-l40s`, and in
[`guidellm-job/h200/model/kustomization.yaml`](guidellm-job/h200/model/kustomization.yaml) for
`gemma-4-31b`. Then:

```bash
oc apply -k manifests/08-evalhub/guidellm-job/base               # shared prefix, L40S
oc apply -k manifests/08-evalhub/guidellm-job/h200/shared-prefix # shared prefix, H200
oc logs -n maas-benchmarks -f job/guidellm-shared-prefix
```

`guidellm-job/no-prefix/` and `guidellm-job/h200/no-prefix/` run the control workload (Job
`guidellm-no-prefix`). A Job cannot be changed after it is created: for the next run, delete it
(the reports stay on the PVC `benchmark-results`), change `SEED`, and apply again. The Job trusts
the cluster's CA bundle through `SSL_CERT_FILE` (to test with an internal CA).

## Verify

With the helpers from step 6 defined, in the working directory with the templates:

```bash
oc get evalhub -n maas-benchmarks evalhub                        # phase Ready
oc get secret -n maas-benchmarks maas-api-key test-data-s3       # both exist (names only)
render shared-prefix random 16 | python3 -m json.tool > /dev/null && echo "template ok"
render shared-prefix random 16 | grep -n '<\|@' || echo "no placeholders left"
oc get jobs,pods -n maas-benchmarks                              # one benchmark job at a time
```

Expected: `submit` prints `job <id>: completed` for each job, and the report prints one row per
job with values (not `n/a`) for the latency columns. A row with `n/a` everywhere means that
vLLM reported no requests for that model in the window.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| A tokenizer file is empty or the JSON check fails | The `oc exec` stream was cut | Copy that file again before the upload |
| Eval Hub job fails in the init container with a certificate error | The S3 endpoint uses a private CA; the init container trusts only public CAs | Use an `http://` endpoint inside the cluster, or the PVC alternative |
| `submit` prints `rejected` | Placeholders not set, or the provider is unknown | Check `render` output; after an Eval Hub pod restart with SQLite, register the provider again and update `<provider-id>` |
| Failed requests (HTTP 500) at the start of a job; an error storm at 32 | Eval Hub starts all requests at once; gateway authorization checks miss their 200 ms deadline (stage 03, "Authorization under load") | Stay at 16 concurrent requests or below, test more Authorino replicas, or use the plain GuideLLM Job with `RAMPUP` |
| `mean_ttft_ms` and `mean_itl_ms` read 0 | Thinking is on, and GuideLLM measures answer tokens only | Use the vLLM percentiles from the report script |
| Requests fail after 30 seconds | The job sidecar has a fixed 30 second timeout per request | Keep outputs short (the workloads use 128 tokens) |
| GuideLLM pod is OOMKilled | Many failed requests are kept in memory (error storm) | Fix the cause of the errors first; the limit is already 8Gi |
| Tokenizer copy Job stays `Pending` | No node with the `nvidia.com/gpu.product` value of the Job | Use `tokenizer/` for L40S and `tokenizer-h200/` for H200 |
| Tokenizer copy fails with "permission denied" | The storage driver ignores the pod's fsGroup and leaves the volume writable only by root | Check `oc get csidriver <provisioner> -o jsonpath='{.spec.fsGroupPolicy}'` (`None` means fsGroup is ignored) and use another storage class |
| EvalHub with PostgreSQL does not become ready (database dial timeout) | A NetworkPolicy blocks `maas-benchmarks` | Allow TCP 5432 from `maas-benchmarks` |
| Re-applying the plain GuideLLM Job, or applying `tokenizer-h200/` after `tokenizer/`, fails with "field is immutable" | A Job with the same name exists, and Jobs cannot be changed | Delete the old Job (the files stay on the PVC), change `SEED` for a GuideLLM run, apply again |
| Report shows `n/a` | Wrong model name, no `cluster-monitoring-view`, or no requests in the window | Check `model.name` in the job and your monitoring access; see `--offset` in `scripts/benchmarks/` |

Design choices, workloads, limits of Eval Hub, development cluster results and sources:
[NOTES.md](NOTES.md).
