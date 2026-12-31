# Benchmark history — EfestoAI H100 Qwen4

**English** · [Italiano](benchmark-history.it.md)

## Reference run — 2026-12-31 (H100 NVL 96 GB)

Served configuration: 4 slots, 1,048,576-token shared KV pool, FP8 KV
cache, DFlash2 auto. Measured on the reference node's unified stack (same
engine build — Perence `a2c1e65` + `patches/h100-nvl` — and same H8
checkpoint as the distribution). Driver 580.178.04, CUDA 13.0.2.

| Concurrency | Total tok/s | TTFT p50 | DFlash2 acceptance | Speculative speedup |
|---|---:|---:|---:|---:|
| 1 | 662.9 | 12.5 ms | 72.3% | 1.00x |
| 2 | 1,044.4 | 11.8 ms | 73.4% | 1.58x |
| 4 | 1,472.6 | 15.6 ms | 73.4% | 2.22x |

Provenance: session measurement on the reference node (raw outputs on the
host); the distribution campaign re-measures under the frozen protocol
and stores raw results in `benchmarks/results/<run-id>/`.

## Upstream published results (Perence, H100 SXM 80 GB)

From the [Perence README](https://github.com/PcificLtd/perence)
(700 W H100, Qwen4-35B-A3B FP8 + DFlash2):

| Metric | Value |
|---|---:|
| Single reply generation | **591.4 tok/s** |
| Across 64 requests | **5,271.7 tok/s** |
| Ready (prepared model in host memory) | **1.364 s** |
| Shared token positions | 1,048,576 |

## Protocol provenance (Jetson AI Lab)

The distribution benchmark protocol is the Thor repo's frozen
`jetson-ai-lab-protocol-T01` (2026-12-27): NVIDIA genai-benchmarking
tutorial methodology, `jetson-llm-benchmark` skill, frozen SPEED-Bench +
CNN/DailyMail + word-soup + long-context workloads (checksums in
`benchmarks/protocol/manifest.json`), seed 42, temperature 0, usage-token
accounting, warmup excluded, percentiles per the frozen convention. The
H100 adaptation (chat-only endpoints, natural termination, self-signed
TLS) is documented in
[`benchmarks/protocol/README.en.md`](../benchmarks/protocol/README.en.md).

## Distribution campaign — pending

`release-1.0.0` (C1/C2/C4/C8, 3 replicates, frozen protocol) runs on the
H100 window; results land in `benchmarks/results/release-1.0.0/` and
replace the reference-run table above as the headline numbers (no
regressions vs the 2026-12-31 baseline is the acceptance criterion).
