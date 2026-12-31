---
license: apache-2.0
base_model: Qwen/Qwen4-35B-A3B
base_model_relation: quantized
pipeline_tag: image-text-to-text
tags:
  - qwen4
  - moe
  - fp8
  - h8
  - perence
  - nvidia
  - h100
  - hopper
  - dflash2
  - speculative-decoding
  - multimodal
  - quantized
  - local-inference
  - efestoai
---

# Qwen4-35B-A3B H8 FP8 DFlash2 for NVIDIA H100

> A ready-to-use Qwen4-35B-A3B checkpoint optimized for NVIDIA H100 with the Perence inference engine. The native H8 package includes FP8 E4M3 weights, an integrated BF16 DFlash2 speculative decoding drafter, multimodal vision components, and PLE embeddings. No additional weight conversion is required.

## Overview

**EfestoAI** packages, distributes and reproduces Qwen4-35B-A3B on NVIDIA H100. EfestoAI is not the author of the original model, of the DFlash2 drafter, or of the Perence engine; it owns the integration, the packaging, the distribution and the reproducibility of this deployment.

- **Target hardware:** NVIDIA H100 (Hopper, `sm_90a`) — NVL, SXM and PCIe variants.
- **Inference engine:** [Perence](https://github.com/PcificLtd/perence) (`perence-h100`), a single-GPU Rust + custom CUDA engine with speculative decoding, prefix caching and CUDA graphs.
- **Pre-converted checkpoint:** the whole deployment needs one 73.32 GiB file (`qwen.h8`) plus two small tokenizer files. No re-quantization, no re-packing, no BF16 download.

## Model specifications

| Field | Value |
|---|---|
| Base model | [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B), revision `c93e56b88723044caa5fb44d752795e41f7a0cc8` |
| Architecture | `Qwen4MoeForConditionalGeneration`: MoE language model + vision encoder |
| MoE | 40 layers; 256 experts with top-8 routing; hidden size 2048; MoE intermediate size 512; shared expert; hybrid linear/full attention (full attention every 4 layers); PLE n-gram embeddings; MTP |
| Parameters | ~35B total, ~3B activated per token; of these, ~20B are PLE n-gram embedding parameters (BF16). The 2B MTP layers are **not** in this package: they are replaced by the DFlash2 drafter |
| Weight format | Native **H8 package** (magic `PRCH8F01`) — *not* a Safetensors file |
| Quantization | FP8 E4M3 **per output row** with FP32 per-row scales on 331 projection matrices (including `lm_head`); all remaining components BF16 |
| Drafter | [DFlash2](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2) (RadixArk), revision `162f0a55c9d0649a91eaf7d4514df15f6c5c95c8`, BF16, 395,158,784 parameters (81 tensors) — **integrated in the package** |
| Vision components | BF16 ViT (27 layers, hidden size 1152, patch 16), 333 tensors — integrated in the package; image input |
| Checkpoint size | 78,725,283,840 bytes = **78.73 GB = 73.32 GiB** (single file `qwen.h8`) |
| Maximum context | 1,048,576 tokens (model); the engine shares a 1,048,576-position token pool across conversations |
| Speculative decoding | DFlash2 integrated: verification block of 8 tokens (1 anchor + 7 proposals); engine default `--draft` auto (3–7 proposals), `--draft 0..7` selectable |
| Multimodality | image-text-to-text |
| Target hardware | NVIDIA H100 NVL / SXM / PCIe (`sm_90a`). **Tested on:** 1× H100 NVL 96 GB (driver 580.178.04). SXM/PCIe: targeted by the same `sm_90a` binary, not separately tested for this publication |
| H8 format version | `PRCH8F01`, as produced by Perence `perence-h100` revision `a2c1e654cbb68da42ed0721670a873b5ea37ed44` |
| License | Apache-2.0 (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md)) |

**Intrinsic to the checkpoint** (inside `qwen.h8`): FP8 E4M3 projection weights + FP32 scales, BF16 embeddings/norms/routers, the PLE n-gram table with its metadata, the BF16 DFlash2 drafter, the BF16 vision tower.

**Provided by the Perence runtime** (not file contents): KV-cache precision (FP8 E4M3 default, BF16 optional), speculative-decoding scheduling, prompt/prefix caching, CUDA graphs, chat template, tokenizer, sampling, image preprocessing, encrypted session resume.

## Package contents

`qwen.h8` contains 1,720 tensors:

| Component | Precision | Count | Size |
|---|---|---:|---:|
| Projection matrices (experts, attention, shared expert, linear attention, `lm_head`) | FP8 E4M3 | 331 | 31.78 GiB |
| Per-row quantization scales | FP32 | 331 | 0.12 GiB |
| PLE n-gram table (`[160003584, 128]`, last tensor, 4096-byte aligned) | BF16 | 1 | 38.15 GiB |
| PLE metadata (`layer_multipliers`, `ngram_heads_offsets`, `ngram_heads_vocab_sizes`) | I64 | 3 | 280 B |
| Token embedding | BF16 | 1 | 0.95 GiB |
| DFlash2 drafter (`draft.*`) | BF16 | 81 | 0.74 GiB |
| Vision tower (`model.visual.*`) | BF16 | 333 | 0.83 GiB |
| Norms | BF16 | 154 | 1.3 MiB |
| Routers, gates, convolutions, states | BF16 | 485 | 0.75 GiB |

**Required externally (2 files, ~4.8 MB):** `tokenizer/tiktoken.model` and `tokenizer/tokenizer_config.json`. The engine reads exactly these two; the chat template is built into the engine.

**Not needed separately:** the DFlash2 repository, the original BF16 model (33 Safetensors shards) and the vision encoder — all are incorporated in `qwen.h8`. The original BF16 checkpoint is needed again only to re-pack a new revision.

## Quantization details

- **FP8 E4M3 per output row.** For every quantized row: `peak = max|w|` over the row, `scale = max(peak / 448, 1 ulp)`, each value stored as `encode_fp8_e4m3(w / scale)`. One FP32 scale per output row, stored as a `.scale` tensor paired 1:1 with its matrix (e.g. `experts.gate_up_proj` → 262,144 scales = 256 experts × 1024 rows; `lm_head` → 248,320 scales = vocabulary).
- **Quantized matrices:** expert `gate_up_proj`/`down_proj`, shared expert gate/up/down, `q/k/v/o_proj`, linear-attention `in_proj_qkv`/`in_proj_z`/`out_proj`, `lm_head`.
- **Kept in BF16:** embeddings, norms, routers/gates, attention convolutions and states, the vision tower, the DFlash2 drafter (byte-identical to the upstream checkpoint, 81/81 tensors verified), and the PLE table.
- **PLE table:** 38.15 GiB BF16, **host-resident** (memory-mapped, not copied to VRAM); it is the last tensor of the file.
- **Drafter:** BF16, integrated; used by the runtime for speculative decoding.
- **KV cache:** FP8 E4M3 — a *runtime configuration* (`--kv-dtype fp8`, default for the Fp8 format; `--kv-dtype bf16` optional). This is distinct from the weight format.
- **Numerics:** F32 accumulation in the FP8 tensor-core path; router, normalization and recurrent state keep higher precision.

## Hardware and software requirements

- **GPU:** NVIDIA H100 NVL, SXM or PCIe (Hopper, `sm_90a`). Measured deployment: 1× H100 NVL 96 GB, driver 580.178.04.
- **VRAM (measured, `--slots 4 --capacity 1048576 --kv-dtype fp8`):** weights 36.03 GiB + KV cache 10.33 GiB + index 0.63 GiB ≈ **47.0 GiB reserved**; ~52.9 GiB observed on the card including CUDA context and graphs.
- **Host RAM:** the PLE table (38.15 GiB) stays in host memory — at least ~48 GB free recommended (the reference host has 503 GB). A cold disk or scarce host memory slows requests.
- **CUDA / driver:** the engine links `libcudart.so.13` / `libcublas.so.13` (reference container `nvidia/cuda:13.0.2-runtime-ubuntu22.04`); the host driver must support CUDA 13 (R580 or newer).
- **Perence:** revision `a2c1e654cbb68da42ed0721670a873b5ea37ed44` or later with the same `PRCH8F01` format. Build:
  ```sh
  RUSTFLAGS="-C target-cpu=native" cargo build --release --locked -p perence-h100 --features hopper --bins
  ```
- **Portability limits:** the binary is x86-64 built with `target-cpu=native` — rebuild it if the target CPU has a different ISA baseline. The checkpoint itself is architecture-agnostic data and is portable across H100 variants. Portability to a second machine was analyzed statically, not verified by execution (see below).

## Quick start

1. **Download** the checkpoint and tokenizer (no conversion):

   ```sh
   hf download EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2 \
     qwen.h8 tokenizer/tiktoken.model tokenizer/tokenizer_config.json \
     --local-dir qwen4-h8
   ```

2. **Verify integrity:**

   ```sh
   sha256sum qwen4-h8/qwen.h8
   # expected: 46f17c5aeabe6b15f25a3e13b814420a302073cac2a71a68c0d7083ca37951d9
   # optional, after building Perence (internal Merkle payload digest):
   target/release/h100-pack --verify qwen4-h8/qwen.h8
   ```

3. **Serve with Perence** (model name `Qwen4-35B-A3B-FP8`, OpenAI-compatible `/v1/chat/completions`):

   ```sh
   target/release/perence-h100 qwen4-h8/qwen.h8 qwen4-h8/tokenizer \
     --host 0.0.0.0 --port 18000 --slots 4 --capacity 1048576 --kv-dtype fp8
   ```

4. **EfestoAI project stack (verified on the H100):** the reference deployment runs the `efestoai-h100-unified` compose stack (nginx gateway + token auth + engine + dashboard). The engine service mounts the model directory read-only at `/models` and runs `perence-h100 /models/qwen.h8 /models/qwen --host 127.0.0.1 --port 18000 --slots 4 --capacity 1048576 --kv-dtype fp8 --timings`. Project repository: <https://github.com/xcesco/efestoai-h100-qwen4> (documentation in progress).

## Performance

Two clearly separated sources of numbers:

**Upstream Perence** (1× H100 SXM 80 GB, from the [Perence README](https://github.com/PcificLtd/perence) at revision `a2c1e65`): 591.4 tokens/s single-stream generation; 5,271.7 tokens/s total across 64 requests; 1.364 s to ready with the model already in host memory.

**EfestoAI measurements** (1× H100 NVL 96 GB, 2026-12-31, `benchmark-perence.py`: 8 requests × 32,768 tokens, temperature 0, thinking enabled, `--draft` auto, `--kv-dtype fp8`, `--slots 4`; script and configuration archived with the results):

| Concurrency | Total tok/s | Mean decode tok/s | Median TTFT | Draft acceptance | Speedup vs 1 |
|---:|---:|---:|---:|---:|---:|
| 1 | 662.9 | 682.5 | 12.5 ms | 72.3% | 1.00 |
| 2 | 1044.4 | 546.1 | 11.8 ms | 73.4% | 1.58 |
| 4 | 1472.6 | 400.1 | 15.6 ms | 73.4% | 2.22 |

The two sets are **not directly comparable** (different H100 variants, power limits and request mixes). The EfestoAI numbers come from a single dated run and are reproducible with the archived script; they are reported as measured, without further consolidation.

## Compatibility and limitations

- The H8 format (`PRCH8F01`) requires **Perence** (`perence-h100`) or a compatible loader.
- `qwen.h8` is **not a Safetensors file** and is **not directly loadable** by Transformers or vLLM from this repository.
- Portability to other H100 variants (SXM/PCIe) was **analyzed statically** (arch-agnostic data layout, `sm_90a` binary target) and **not yet verified by execution** on a second machine.
- The **drafter is incorporated** in the checkpoint: no separate DFlash2 download is needed.
- The original checkpoint's **MTP layers are not included** (replaced by the DFlash2 drafter).
- The **PLE table requires ~41 GB of host memory** at runtime.
- The engine binary is built with `target-cpu=native`: rebuild on a different CPU baseline.

## License and acknowledgements

- **Apache-2.0** — original model Qwen4-35B-A3B (Qwen team) and drafter DFlash2 (RadixArk). See [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for attribution and the list of modifications.
- **Perence** inference engine: MIT (PcificLtd) — code and packer, not the weights.
- **EfestoAI**: integration, packaging, distribution and reproducibility of this model on NVIDIA H100.

Changes applied to the original weights: per-row FP8 E4M3 quantization of the projection matrices with FP32 scales; integration of the DFlash2 drafter, the PLE table (re-assembled from 128 shards) and the vision tower into a single `PRCH8F01` package; MTP layers omitted. Produced by Perence `h100-pack`; payload integrity verified with `h100-pack --verify` (SHA-256 Merkle digest) and the whole file with SHA-256.
