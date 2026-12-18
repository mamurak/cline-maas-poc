# Optional model: Nemotron 3.5 Super VL

Deploys
[nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4](https://huggingface.co/nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4)
on one H200 and registers it with MaaS as `nemotron-3-5-super-vl`. It is a hybrid Mamba-2, MoE
and attention model with a vision encoder (120B parameters, 12B active, about 75 GB of NVFP4
weights), with tool calling, reasoning, native MTP speculative decoding and a context of up to
1,048,576 tokens (the manifest sets 262144). Status: **not validated by Red Hat**, drafted, to
test.

## Directories

| Directory | Content | GPUs |
|---|---|---|
| `nemotron-3-5-super-vl/` | LLMInferenceService and MaaSModelRef `nemotron-3-5-super-vl`, upstream vLLM 0.35.0 image, model files from S3 | 1x H200 |
| `../s3-secret-template.yaml` | Template for the Secret `model-storage-s3` (shared with the other S3 models) | |
| `../../05-subscriptions/h200-nemotron-3-5-super-vl/` | Stage 05 access policy and subscriptions with this model added | |

## Prerequisites

The same as [Inkling 2 Mini](../inkling-2-mini/README.md#prerequisites): the upstream vLLM
0.35.0 image (same digest, so mirror it once), model files from S3, the shared
`model-storage-s3` Secret, CUDA 13.2. Differences:

- **Model files.** About 75 GB in S3 and on the node's ephemeral storage:

  ```bash
  hf download nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4 \
    --revision ae1368329b1fc76b71534c5d04b87b35d9cc6e15 --local-dir nemotron-3-5-super-vl-nvfp4
  rm -rf nemotron-3-5-super-vl-nvfp4/.cache
  aws s3 sync nemotron-3-5-super-vl-nvfp4/ \
    s3://<bucket-name>/models/nemotron-3-5-super-vl-nvfp4/ae136832/ \
    --endpoint-url https://<s3-endpoint>
  ```

  The model card names the OpenMDW 1.1 license (`license: other` on Hugging Face). Check it
  before use.
- **Remote code.** `--trust-remote-code` is required: vLLM v0.35.0 runs the model natively
  (`NemotronH_Omni_Reasoning_V3` in `vllm/model_executor/models/registry.py`) but has no
  built-in config class for `nemotron_h_omni`, so it loads `configuration_nemotron_h_omni.py`
  from the model files. Upload only the pinned revision.
- **Host memory.** Requests 128 Gi and limits 192 Gi, more than the other H200 models.

## Placeholders

| Placeholder | File | Meaning |
|---|---|---|
| `<bucket-name>` | `nemotron-3-5-super-vl.yaml`, `spec.model.uri` | bucket with the model files; keep the prefix and the trailing slash |
| `<access-key-id>`, `<secret-access-key>`, `<region>`, `<s3-endpoint>` | `../s3-secret-template.yaml` | S3 credentials and endpoint |

## Apply

```bash
oc kustomize manifests/04-models/nemotron-3-5-super-vl
oc apply -k manifests/04-models/nemotron-3-5-super-vl
oc apply -k manifests/05-subscriptions/h200-nemotron-3-5-super-vl
```

To serve both optional models, list both components in one stage 05 overlay (see the stage 05
README). GitOps: as for the other stage 04 directories; the Secret stays a manual step.

## Verify

```bash
oc get llminferenceservice,maasmodelref nemotron-3-5-super-vl -n maas-models
oc logs -n maas-models <pod> -c main | grep -iE 'vllm version|marlin|mamba|mtp|max_model_len|KV cache'
```

## Client notes

- Reasoning is on by default. A request turns it off with
  `"chat_template_kwargs": {"enable_thinking": false}` or lowers it with
  `{"enable_thinking": true, "medium_effort": true}` (model card). Reasoning and answer share
  `max_tokens`; set a generous maximum output.
- Each request can contain one image and one video (model card).

## Troubleshooting

| Symptom | Cause and action |
|---|---|
| `main` fails with an unknown flag | A flag removed in vLLM 0.35.0 was added back (for example `--mamba-cache-mode`) |
| Pod OOMKilled during startup | Host memory limit too low for the chosen context length; see "Where the settings come from" |
| `storage-initializer` errors | As for [Inkling 2 Mini](../inkling-2-mini/README.md#troubleshooting) |

## Where the settings come from

- **vLLM flags** follow the model card's command for 2x H100, which the card says to use with
  tensor parallelism 1 on one H200, including the Mamba cache settings, MTP with three draft
  tokens and the parsers `qwen3_coder` and `nemotron_v3`. All flags exist in vLLM v0.35.0
  except `--mamba-cache-mode=align`. vLLM 0.35.0 removed that flag; prefix caching now implies
  the same behaviour (`vllm/config/cache.py`, compared with tag `v0.32.0`). The manifest leaves
  it out, because vLLM rejects unknown flags.
- **NVFP4 on Hopper.** vLLM runs NVFP4 linear and MoE layers on H200 with FP4 Marlin kernels
  (4-bit weights, BF16 activations): `vllm/model_executor/layers/quantization/modelopt.py`,
  `vllm/model_executor/layers/fused_moe/oracle/nvfp4.py`.
- **Comparison with an InferenceService deployment of the same model** (four GPUs, tensor
  parallelism 4, Red Hat AI Inference preview image with vLLM 0.31.0, `--max-model-len=65536`):
  - One H200 holds the 75 GB of weights, so this manifest needs no tensor parallelism. It
    also needs no larger `/dev/shm` and no NCCL settings.
  - It uses an LLMInferenceService with a MaaSModelRef instead of an InferenceService, so
    MaaS handles authentication, subscriptions and token limits.
  - In that deployment, raising the context to 262,144 tokens caused an OOMKill at a 64 Gi
    memory limit, hence the higher limit here.

## To test

| # | Test | Expected result |
|---|---|---|
| 1 | S3 download of 88 weight shards plus the custom code files | all files in `/mnt/models`; download time noted |
| 2 | Host memory peak during startup (`oc adm top pod`) | below the 192 Gi limit; lower the limit if far below |
| 3 | Startup log | vLLM 0.35.0, Marlin NVFP4 kernels, FlashInfer Mamba backend, MTP drafter loaded, no unknown-flag error |
| 4 | KV and Mamba cache at `--max-model-len=262144` | many full-length sessions fit (only the attention layers keep a KV cache); raise towards 1048576 if useful |
| 5 | MTP acceptance rate with real agent prompts (`vllm:spec_decode_*` metrics) | clearly above zero; otherwise remove `--speculative-config` |
| 6 | Tool calling with `qwen3_coder`, streamed and not streamed, with thinking on and off | valid `tool_calls`; reasoning in the `reasoning` field |
| 7 | Streamed chat completion with `stream_options.include_usage` through MaaS | final chunk contains `usage`; token limits apply |
| 8 | Image input | answer refers to the image content |
| 9 | Decode speed and latency with GuideLLM (stage 08) | baseline numbers for comparison with the other models |
