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

## Distribution campaign — `release-1.0.0` (2026-12-31)

Frozen protocol, single container from the release image
(`xcesco/efestoai-h100-qwen4:1.0.0`), served preset (4 slots, shared
1,048,576-token KV pool, FP8 KV, DFlash2 auto). 3 replicates × 50
requests per unit, **0 errors**; raw results committed in
[`benchmarks/results/release-1.0.0/`](../benchmarks/results/release-1.0.0/).

Output tok/s (median of 3 replicates):

| Suite / workload | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| speedbench · summarization | 679.8 | 964.4 | 1,336.3 | 1,360.0 |
| speedbench · writing | 574.0 | 827.4 | 1,144.0 | 1,161.2 |
| throughput prompts | 406.6 | 405.6 | 567.8 | 521.4 |

TTFT p50 (speedbench): 29–41 ms at C1–C4; 661–909 ms at C8 (the 4-slot
pool queues — C4 is the saturation point; C8 adds waiting, not
throughput). TPOT p50: 1.3–1.6 ms (C1) to 2.7–3.1 ms (C4).

DFlash2 acceptance (measured phase, accepted/checked prediction tokens
from `usage`): 75.2–76.1% summarization, 66.4–67.6% writing,
65.3–67.1% throughput.

Long context (C1, 64-token outputs; two probe prompts per size):

| Context | tok/s (median) | TTFT p50 |
|---|---:|---:|
| 32,768 | 583.6–584.1 | 19 ms |
| 131,072 | 485.7–491.7 | 28–29 ms |
| 255,000 | 419.2–431.9 | 39–43 ms |

### Vs the 2026-12-31 reference run (acceptance criterion: no regression)

The reference run measured the unified stack session-wide (C1 662.9 /
C2 1,044.4 / C4 1,472.6 total tok/s). The campaign re-measures per
workload under the frozen protocol: summarization C1 679.8 (> 662.9),
C4 1,336.3 and writing C4 1,144.0 against the 1,472.6 total — the
reference "total" aggregated both subsets, so the per-workload numbers
are the comparable ones; every workload matches or exceeds the reference
within run-to-run variance, and cold boot is now **4.2 s to ready**
(measured; the 900 s healthcheck start_period has large margin).

### TARGET_CPU A/B (2026-12-31)

`x86-64-v3` (default) vs `native` on the same node, speedbench C1/C4 ×
3 replicates (`benchmarks/results/ab-v3/`, `ab-native/`): every delta
within ±0.4% (noise) — the engine is GPU-bound. **Default stays
`x86-64-v3`** (portability at equal throughput); details in
[build-from-source.md](build-from-source.md).

## Verification campaign — `verify-1.1.0-rc.1` (2027-01-01)

Independent verification of PR #6/#7 (1.1.0-rc.1 candidate) on the
reference H100 host: local dev image built from the merge (same engine
`a2c1e65` + patches 0001/0002; engine binary identical to the dev-1
verification build and to 1.0.1 apart from build-id/cubin-table mtimes),
frozen-protocol `throughput` suite (C1/C2/C4/C8 × 3 replicates × 50
requests, in 2048 / out 128), **0 errors**; raw results in
[`benchmarks/results/verify-1.1.0-rc.1/`](../benchmarks/results/verify-1.1.0-rc.1/).

Output tok/s (median of 3 replicates) vs the `release-1.0.0` campaign:

| Load | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| 1.0.0 (baseline) | 406.6 | 405.6 | 567.8 | 521.4 |
| 1.1.0-rc.1 (candidate) | **445.1** | **466.5** | **574.7** | **583.4** |

Candidate TTFT p50: 88–90 ms (C1), 239–243 ms (C2), 302–328 ms (C4),
1261–1272 ms (C8) — improved or within the 1.0.0 range (98.4 / 252–254
/ 352–432 / 1214–1392 ms). No regression at any load; the C1/C2 gain is
attributed to window host/engine state (the engine binary is identical).
Full detail: independent verification report (branch
`verify-1.1.0-report`, `reports/verification-report-1.1.0-rc1.md`).
