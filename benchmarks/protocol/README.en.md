# Jetson AI Lab benchmark protocol — EfestoAI H100 Qwen4

**English** · [Italiano](README.md)

A single client, `benchmarks/runner/h100_bench.py` (stdlib Python 3, no
container, no `vllm bench serve`), against the service gateway:
OpenAI-compatible API on port 8000 over self-signed HTTPS, mandatory
Bearer key. Identical request calendar, metric definitions and
post-processing to the Thor protocol (`xcesco/efestoai-thor-qwen4`,
`jetson-ai-lab-protocol-T01`, 2026-12-27): NVIDIA genai-benchmarking
methodology + `jetson-llm-benchmark` skill + frozen SPEED-Bench datasets,
adapted to the Perence engine endpoints on H100.

## H100 adaptation (endpoint facts verified live, 2026-12-31)

- **`/v1/chat/completions` only**: the Perence engine exposes no
  `/v1/completions` and no `/v1/messages` (documented 404s). The
  `throughput` suite therefore rides the chat endpoint with NATURAL
  termination and a `max_tokens` cap (default 128): `ignore_eos` does not
  exist on this engine. Real `completion_tokens` and `finish_reason` are
  recorded per request (declared divergence from the Thor client, whose
  throughput suite used `/v1/completions` + `ignore_eos`).
- **Reasoning**: the DFlash2 model thinks; `reasoning_content` deltas
  count as deltas (TTFT/ITL = first delta of ANY kind, same policy as the
  Thor client).
- **Self-signed TLS**: the gateway generates its certificate at every
  start; the client accepts `--insecure` (the trust anchor is the API
  token, not the certificate).
- **Distribution concurrency**: default C1/C2/C4/C8 (requirement §15);
  the full Thor protocol (C1+C8, 3 replicates) stays available via the
  `CONCURRENCY=1,8 REPLICATES=3` knobs.

## Suites

| Suite | Endpoint | Input | Output | Requests | Concurrency | EOS |
|---|---|---|---|---|---|---|
| `throughput` | `/v1/chat/completions` | seeded word soup ~2048 tokens (target) | ≤128 (cap, natural) | 50/replicate | C1,C2,C4,C8 (default) | natural |
| `speedbench/writing` | `/v1/chat/completions` | frozen subset (80) | ≤256 (cap, natural) | 80/replicate | C1,C2,C4,C8 | natural |
| `speedbench/summarization` | `/v1/chat/completions` | frozen subset (80) | ≤256 (cap, natural) | 80/replicate | C1,C2,C4,C8 | natural |
| `longctx` 32K/128K/255K | `/v1/chat/completions` | workload `longctx_*.json` | ≤64 (cap, natural) | 2 probes/replicate (explicit cold+warm) | C1 | natural |

Replicates: default 1 (`REPLICATES=3` for the full protocol). Warmup:
throughput 10 requests (NVIDIA skill convention), SPEED-Bench 2; both
recorded with `phase="warmup"` and excluded from statistics. Seed 42,
temperature 0, configurable 600 s/request timeout. The workloads
(SPEED-Bench + throughput + longctx) are the SAME frozen files as the
Thor protocol — checksums in `manifest.json`.

## Metric definitions (binding, unchanged from the Thor protocol)

- **Output tok/s** (suite) = total generated tokens (`usage` fields) /
  elapsed window (first request start → last completion). Includes TTFT,
  as in NVIDIA's tutorial; a practical serving metric.
- **TTFT** = request submission to first non-empty delta.
- **ITL** = inter-chunk latency (a chunk may contain multiple tokens;
  declared divergence from the per-token ITL of `vllm bench serve`).
- **TPOT** = (e2e − TTFT) / (completion_tokens − 1) per request; the
  permitted pure-decode estimate.
- **E2E**, successes/errors, actual tokens (`usage`), `finish_reasons`,
  `cached_tokens`, `reasoning_tokens`.
- **Percentiles (frozen convention)**: TTFT mean/p50/p95/p99;
  TPOT, ITL and E2E mean/p50/p99 — p95 only for TTFT.
- Token counts always come from `usage`, never the count of SSE events;
  `stream_options.include_usage=true`.

## Raw results (JSONL schema, unchanged)

`raw-results.jsonl`, one record per line, `schema: 1`:

- `kind="request"`: `suite, subset, concurrency, replicate, phase
  (warmup|measure|probe-1|probe-2), index, status (ok|error), error,
  http_status, ttft_s, itls_s[], n_deltas, finish_reason, usage{...},
  e2e_s`.
- `kind="unit_summary"`: one per unit (suite × subset × concurrency ×
  replicate) plus `window_s, n_ok, n_error, output_tok_s, req_tok_s,
  total_completion_tokens, cached/reasoning totals, finish_reasons,
  usage_missing`; longctx adds `workload_id` and `observed_cache`
  (cold/warm OBSERVED via `cached_tokens`, never assumed). Per-unit
  percentiles: `ttft_s` mean/p50/p95/p99; `tpot_s`/`itl_s`/`e2e_s`
  mean/p50/p99 (p95 for TTFT only).

Summaries: `summary.json` (medians across replicates per unit),
`summary.csv` (one row per unit), `manifest.json` (protocol + workload
checksums + environment; API key masked). `checkpoints.json` enables
resume: re-running the same command skips completed units (`--force` to
redo, `--no-resume` to ignore).

## Repeatable launch

```bash
# distribution campaign (C1,C2,C4,C8; detached + resumable)
make benchmark                     # RUN_ID/CONCURRENCY/REPLICATES/SUITES via env

# status of the running/last campaign
make benchmark-status RUN_ID=<run-id>

# equivalent direct command (same output dir = resume)
python3 -I benchmarks/runner/h100_bench.py \
    --base-url https://127.0.0.1:8000 --insecure --model qwen4 \
    --key-file <install-dir>/secrets/api-key \
    --suites throughput,speedbench,longctx \
    --concurrency 1,2,4,8 --replicates 1 \
    --output-dir benchmarks/results/<run-id>

# client automated tests (mock SSE, no GPU)
python3 -m pytest tests/bench -v
```

No secrets in the repository: key via `EFESTOAI_API_KEY` /
`BENCH_API_KEY` env, `--api-key` or `--key-file` (never committed, never
logged).

## Frozen NVIDIA sources (provenance: Thor repo, 2026-12-27)

Genai-benchmarking tutorial, Qwen4-35B-A3B model page,
`NVIDIA-AI-IOT/jetson-ai-lab` (rev `1291c46b...`), `NVIDIA/skills`
`jetson-llm-benchmark` skill (rev `6082b69f...`), `nvidia/SPEED-Bench`
dataset (rev `9a5e0b3e...`) and `abisee/cnn_dailymail` (rev
`96df5e68...`). Checksums of the frozen files in `manifest.json`.
