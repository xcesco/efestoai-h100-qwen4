# NOTICE

Qwen4-35B-A3B H8 FP8 DFlash2 for NVIDIA H100 — EfestoAI packaging.

This repository redistributes a derived checkpoint of Qwen4-35B-A3B together with the
DFlash2 speculative-decoding drafter, quantized and packaged for NVIDIA H100 with the
Perence inference engine.

## Original works

| Work | Author | License | Revision | Source |
|---|---|---|---|---|
| Qwen4-35B-A3B (original BF16 model) | Qwen team | Apache-2.0 | `c93e56b88723044caa5fb44d752795e41f7a0cc8` | https://huggingface.co/Qwen/Qwen4-35B-A3B |
| Qwen4-35B-A3B-Dflash2 (DFlash2 drafter) | RadixArk | Apache-2.0 | `162f0a55c9d0649a91eaf7d4514df15f6c5c95c8` | https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2 |
| Perence (inference engine, `h100-pack`, `perence-h100`) | PcificLtd | MIT (code) | `a2c1e654cbb68da42ed0721670a873b5ea37ed44` | https://github.com/PcificLtd/perence |

## EfestoAI contribution

EfestoAI (https://github.com/xcesco/efestoai-h100-qwen4) provides the **integration,
packaging, distribution and reproducibility** of the model on NVIDIA H100. EfestoAI does
not claim authorship of the original model, of the drafter, or of the engine.

## Modifications in this package

The checkpoint `qwen.h8` (native format `PRCH8F01`) is derived from the works above with:

1. Per-row FP8 E4M3 quantization of 331 projection matrices (including `lm_head`), with
   FP32 per-output-row scales.
2. Re-assembly of the PLE n-gram table from 128 source shards into a single BF16 tensor
   (38.15 GiB, host-resident at runtime), with its I64 metadata tensors.
3. Integration of the complete BF16 DFlash2 drafter (81 tensors, byte-identical to the
   upstream checkpoint) and of the BF16 vision tower (333 tensors).
4. Omission of the MTP layers of the original checkpoint (replaced by the DFlash2
   drafter at runtime).

Produced by Perence `h100-pack`; payload verified with `h100-pack --verify` and the whole
file with SHA-256 (`46f17c5aeabe6b15f25a3e13b814420a302073cac2a71a68c0d7083ca37951d9`).

## License

Apache License 2.0 — see [LICENSE](LICENSE). Copyright notices of the original works are
retained as required by the license; modifications are stated above.
