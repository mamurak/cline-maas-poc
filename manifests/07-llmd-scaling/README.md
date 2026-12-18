# Stage 07: scaling with llm-d scheduling

Compares two ways of spreading requests over the replicas of one model: a random replica per
request (baseline), and the llm-d endpoint picker, which scores replicas by prefix cache
affinity, queue depth and KV cache utilisation (the default). Only the endpoint picker
configuration changes, so the vLLM pods, their warm-up and their caches stay the same between
the runs. The benchmarks come from stage 08.

**Status:** L40S drafted, runs on the development cluster. H200 drafted, not tested on H200
hardware (to test).

## Directories

| Directory | Content | GPU need | Status |
|---|---|---|---|
| `l40s/scheduler-configs/` | ConfigMap `gemma-4-31b-l40s-scheduler` with both endpoint picker configurations (`random`, `intelligent`) | none | drafted, runs on the development cluster |
| `l40s/random/` | Stage 04 `l40s/gemma-4-31b/` (`gemma-4-31b-l40s`, 2 replicas of 2x L40S), endpoint picker set to `random` | 4x L40S (2 per replica, each pair on one node) | drafted, runs on the development cluster |
| `l40s/intelligent/` | The same, endpoint picker set to `intelligent` (the default) | 4x L40S (2 per replica, each pair on one node) | drafted, runs on the development cluster |
| `h200/scheduler-configs/` | ConfigMap `gemma-4-31b-scheduler`, same content as the L40S one | none | drafted, to test |
| `h200/random/` | Stage 04 `h200/` (`gemma-4-31b` and `gpt-oss-120b`), `gemma-4-31b` scaled to 2 replicas of 1x H200, endpoint picker set to `random` | 3x H200: 2 for `gemma-4-31b`, 1 for `gpt-oss-120b` | drafted, to test |
| `h200/intelligent/` | The same, endpoint picker set to `intelligent` (the default) | 3x H200 | drafted, to test |

The scheduler pod needs no GPU. The `random` and `intelligent` overlays of one hardware path
need the same GPUs: switching between them restarts only the scheduler pod.

**The overlays replace the stage 04 directory while they are in use.** Each overlay includes
the stage 04 model directory and patches it: it adds the scheduler configuration reference and,
on H200, raises `gemma-4-31b` from 1 to 2 replicas. Re-applying the stage 04 directory removes
the reference (KServe keeps the last configuration, see Troubleshooting) and, on H200, scales
back to 1 replica. While the comparison runs, apply the stage 07 overlay instead of the stage
04 directory:

| Hardware | Apply during the comparison | Stage 04 directory it replaces, and to go back to |
|---|---|---|
| L40S | `07-llmd-scaling/l40s/random/` or `l40s/intelligent/` | `04-models/l40s/gemma-4-31b/` |
| H200 | `07-llmd-scaling/h200/random/` or `h200/intelligent/` | `04-models/h200/` |

The H200 overlays include all of `04-models/h200/`, because kustomize cannot include a single
file from another directory. `gpt-oss-120b` is applied unchanged. They are built for a cluster
that uses `04-models/h200/`. On a cluster with `04-models/h200-l40s/`, applying them would add
`gpt-oss-120b`: change the `resources` entry first.

## Prerequisites

- Stages 03 and 05: the MaaS gateway and a subscription that covers the model
  (`05-subscriptions/l40s/` or `05-subscriptions/h200/`).
- Free GPUs as listed above. L40S: four L40S GPUs, two per replica on the same node (the
  development cluster uses one 4x L40S node). H200: three H200 GPUs, one more than stage 04
  `h200/` uses.
- Stage 08 set up for the benchmarks (Eval Hub, provider, tokenizer, MaaS API key).
- Permission to edit LLMInferenceServices and ConfigMaps in `maas-models` (platform owners).
- No other load on the model during the runs.

## Placeholders

Stage 07 has no placeholders of its own. It uses the names of stage 04:

| Value | File | Meaning |
|---|---|---|
| `maas-models` | `*/scheduler-configs/scheduler-configs.yaml`, stage 04 | Model namespace |
| `gemma-4-31b-l40s` | `l40s/*/kustomization.yaml` (patch target), `l40s/scheduler-configs/` (ConfigMap name) | L40S model name from stage 04 |
| `gemma-4-31b` | `h200/*/kustomization.yaml` (patch target), `h200/scheduler-configs/` (ConfigMap name) | H200 model name from stage 04 |
| `replicas: 2` | `h200/*/kustomization.yaml` | Replicas of `gemma-4-31b` during the comparison (stage 04 `h200/` runs 1) |

If you rename a model in stage 04, change the patch target, the ConfigMap name and the `ref` in
the overlays.

## Apply

Set the hardware path once: `HW=l40s` (model `gemma-4-31b-l40s`) or `HW=h200` (model
`gemma-4-31b`).

1. **Deploy the model with the default configuration** through the stage 07 overlay, instead of
   the stage 04 directory:

   ```bash
   oc kustomize manifests/07-llmd-scaling/$HW/intelligent          # review
   oc apply -k manifests/07-llmd-scaling/$HW/intelligent
   ```

   On H200, this starts a second `gemma-4-31b` pod. Wait until both vLLM pods are ready (first
   start up to 30 minutes, see stage 04).
2. **Switch to the baseline** while no benchmark runs, and wait until the new scheduler pod is
   ready (about 85 seconds without an endpoint picker, see Verify):

   ```bash
   oc apply -k manifests/07-llmd-scaling/$HW/random
   ```

3. **Run the stage 08 jobs** ("Run the benchmarks") with `MODEL` set to the model of the
   hardware path: a warm-up job, then the shared-prefix workload at concurrency 4, 8 and 16 and
   the no-prefix workload at 16, one job at a time. Thinking stays on; the latency percentiles
   come from vLLM. Stay at 16 concurrent requests or below with Eval Hub (see Troubleshooting).
4. **Switch to `intelligent`** (step 1 command), wait for the scheduler pod, and run the same
   job list.
5. **Report:** run `scripts/benchmarks/evalhub-report.py` (stage 08, "Results"). It prints one
   row per job, with the vLLM percentiles of each job's model.
6. **Finish:** leave `$HW/intelligent/` applied, or go back to the stage 04 directory from the
   table above. Apply `intelligent` first: KServe keeps the last configuration after the
   reference is removed, so the model keeps the default. On H200, going back to `04-models/h200/`
   scales `gemma-4-31b` to 1 replica and frees one H200.

With GitOps (for example Argo CD), point the application that manages the model at the stage 07
overlay instead of the stage 04 directory while the comparison runs, and switch by changing the
path between `random` and `intelligent`. Two applications that manage the same
LLMInferenceService would keep overwriting each other. Waiting for the scheduler pod, the
benchmark jobs (stage 08) and the report stay manual. Not tested with Argo CD.

## Verify

Read-only:

```bash
MODEL=gemma-4-31b-l40s          # or gemma-4-31b on H200
oc get llminferenceservice -n maas-models "$MODEL" \
  -o jsonpath='{.spec.replicas} {.spec.router.scheduler.config}{"\n"}'
oc get deploy -n maas-models "$MODEL-kserve-router-scheduler" \
  -o jsonpath='{.spec.template.spec.containers[0].args}' | tr ',' '\n' | grep -A1 config-text
oc get pods -n maas-models -l app.kubernetes.io/name="$MODEL"
```

Expected: the selected key (`random` or `intelligent`) in the LLMInferenceService and in
`--config-text` of the scheduler Deployment; 2 replicas; two vLLM pods and one scheduler pod,
all ready. After a switch, only the scheduler pod is new.

For the server view per replica (requests, prefix cache hits, KV cache, queue, GPU activity),
use the PromQL queries in [NOTES.md](NOTES.md#metrics).

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Model requests fail for about 85 seconds after a switch | The scheduler Deployment uses the `Recreate` strategy: no endpoint picker is ready in between | Switch only while no benchmark runs; wait until the new scheduler pod is ready |
| After re-applying the stage 04 directory, `spec.router.scheduler.config` is gone, but the scheduler still runs the last configuration | Stage 04 does not set a configuration, and KServe keeps the last one from the Deployment | Apply the stage 07 overlay again. To return to the default, apply `intelligent` |
| Removing `config` from the LLMInferenceService does not restore the default | Same as above | Apply `$HW/intelligent/`, which sets the default configuration explicitly |
| H200: the second `gemma-4-31b` pod stays `Pending` | Fewer than three free H200 GPUs (the overlay also keeps `gpt-oss-120b`) | Free a GPU; check with `oc describe pod` |
| `oc kustomize` of an H200 overlay fails at `test` on `/spec/replicas` | Stage 04 `h200/gemma-4-31b.yaml` no longer has `replicas: 1` | Review the replica patch in the overlay before you change the test value |
| Failed requests (HTTP 500) at the start of Eval Hub jobs above 16 concurrent requests | Eval Hub starts all requests at once; some gateway authorization checks miss their deadline (stage 03, "Authorization under load") | Stay at 16 or below, or use the plain GuideLLM Job of stage 08, which has a ramp-up (`RAMPUP`), with a new `SEED` per run |
| Low prefix cache hit rate in both configurations | Each shared prefix comes up only a few times per run, or the prefixes fit into one replica's KV cache (likely on H200) | See [NOTES.md](NOTES.md#to-test-on-the-target-hardware) |

Design reasoning, metrics, development cluster results and sources: [NOTES.md](NOTES.md).
