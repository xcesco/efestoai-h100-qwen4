# Checkpoint H8 — Qwen4-35B-A3B-H8-FP8-DFlash2

Il checkpoint servito dal motore è un pacchetto **H8 nativo** (magic
`PRCH8F01`), pubblicato su Hugging Face come
[EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)
(revisione pinnata `7cd460fbdcea06aad6ab7e54583e5f2d721c9a97`).

## Formato H8 (`PRCH8F01`)

| Componente | Precisione | Note |
|---|---|---|
| Modello target (Qwen4-35B-A3B) | **FP8 E4M3** | pesi quantizzati + **residui BF16** + **scale fp32** |
| Drafter **DFlash2** | integrato | 81/81 tensor **byte-identici** a RadixArk/Qwen4-35B-A3B-Dflash2@`162f0a55` — speculative decoding senza binari o pesi separati |
| Tabella PLE n-gram | — | 38,15 GiB, **host-resident** (mmap), non copiata in VRAM |
| Vision tower | — | abilitata (input immagini `image_url`) |

Verifica di publication: `h100-pack --verify` (SHA-256 Merkle su blocchi
da 8 MiB) superato in pubblicazione.

## File e checksum (revisione pinnata)

| File | Bytes | sha256 (prefisso) |
|---|---:|---|
| `qwen.h8` | 78.725.283.840 | `46f17c5a…` (magic `PRCH8F01`) |
| `tokenizer/tiktoken.model` | 4.827.458 | `0962a705…` (origine Qwen/Qwen4-35B-A3B@`c93e56b8`) |
| `tokenizer/tokenizer_config.json` | 7.334 | `905ca410…` (origine Qwen/Qwen4-35B-A3B@`c93e56b8`) |
| **Totale** | **78.730.118.632** | — |

sha256 completi in [`install-manifest.json`](../install-manifest.json)
(e in `huggingface/SHA256SUMS` nel repo). L'installer verifica
size + sha256 + magic a ogni download/reuse (cache sha256 + resume).

## Memoria misurata (nodo di riferimento, H100 NVL 96 GB)

| Componente | VRAM |
|---|---:|
| Pesi | 36,03 GiB |
| KV cache (slots 4, capacity 1.048.576, fp8) | 10,33 GiB |
| Indice | 0,63 GiB |
| **Totale riservato** | **≈ 47 GiB** |

Misura: log `ready` del motore (`device_bytes` + `kv_reserved_bytes` +
`index_reserved_bytes`) + nvidia-smi. Con capacity ridotta (262.144) il
totale scende a ≈ 40 GiB — utile per finestre di test condivise.

## Provenienza

```
Qwen/Qwen4-35B-A3B (Apache-2.0, tokenizer @ c93e56b8)
        + quantizzazione H8 (FP8 E4M3 + résidui BF16 + scale fp32)
        + DFlash2 drafter (RadixArk/Qwen4-35B-A3B-Dflash2 @ 162f0a55,
          Apache-2.0 — 81/81 tensor byte-identici)
        → h100-pack (Pacchetto nativo PRCH8F01, Merkle verify)
        → EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2 @ 7cd460fb (public)
```

Pubblicazione: upload diretto dalla H100 via SSH (tool `hf` /
`huggingface_hub` + Xet), nessun transfer del checkpoint sulla
workstation — dettagli in
[huggingface-publication.md](huggingface-publication.md); audit di
pubblicabilità in [model-publishability-audit.md](model-publishability-audit.md).

## Licenze

- Modello base + drafter: **Apache-2.0** (come le origini HF).
- Motore Perence: **MIT** (sottosmodulo).
- Distribuzione (script/compose/installer/docs): **Apache-2.0**.
