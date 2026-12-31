# EfestoAI H100 Qwen4 1.0.0

**EN** · [IT](#italiano)

First public release of the H100-only containerized distribution of
Perence Qwen4-35B-A3B: one Docker image, one container, one command.

## What you get

- **Model**: Qwen4-35B-A3B **H8 FP8** checkpoint with **integrated
  DFlash2** speculative decoding (served name `qwen4`).
- **Engine**: Perence `a2c1e65` + H100 NVL patches (accept H100 NVL,
  `--served-name` alias).
- **Image**: `xcesco/efestoai-h100-qwen4:1.0.0` @
  `sha256:26a87ad6d6062d289cc912d2f6ca162fba80410c1e8f116f7bf5038c8363db05`
  (linux/amd64, Hopper sm_90a; 1.57 GiB compressed / 2.46 GiB
  extracted). No weights in the image — the 78.7 GB H8 checkpoint is
  downloaded from Hugging Face and mounted read-only.
- **API**: OpenAI-compatible (`/v1/models`, `/v1/chat/completions` with
  streaming, usage, tool calling, images, `enable_thinking`), TLS
  gateway on :8000, Bearer API key (0600, hot-reload, rotation),
  `/health` public, monitoring console at `/ui/`.
- **Validated preset**: 4 slots, 1,048,576-token shared KV pool
  (262,144/slot fair-share), FP8 KV cache, DFlash2 auto, vision on.
  ≈ 47 GiB VRAM (weights 36.03 + KV 10.33 + index 0.63), ≥ 48 GiB RAM.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

The installer verifies platform (x86_64 + H100), Docker, compose v2,
driver, RAM, VRAM, disk and port; pins the image by digest; downloads
and checksums the checkpoint; brings the service up healthy and runs a
smoke test. Updates, reconfiguration, key rotation and rollback are
`install.sh --update / --configure / --rotate-token` (idempotent,
settings and key preserved).

## Benchmarks (frozen Jetson AI Lab protocol, 3 replicates, 0 errors)

Output tok/s (median), served configuration:

| Workload | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679.8 | 964.4 | 1,336.3 | 1,360.0 |
| SPEED-Bench · writing | 574.0 | 827.4 | 1,144.0 | 1,161.2 |
| Throughput prompts | 406.6 | 405.6 | 567.8 | 521.4 |

TTFT p50 29–41 ms at C1–C4; at C8 the 4-slot pool queues (661–909 ms)
— C4 is the saturation point. DFlash2 acceptance 66–76% per workload.
Long context (C1): 584 tok/s @32k, 419–432 @255k. Cold boot to ready:
**4.2 s**. Raw results:
[`benchmarks/results/release-1.0.0/`](https://github.com/xcesco/efestoai-h100-qwen4/tree/master/benchmarks/results/release-1.0.0).
TARGET_CPU A/B (`x86-64-v3` vs `native`): deltas within ±0.4% → the
portable default stays.

## Known limits

- H100-only (x86_64 + Hopper sm_90a; the installer refuses anything else).
- No `/v1/messages` (Anthropic) — Claude Code needs a translation proxy.
- Self-signed TLS regenerated at every boot (browser warning expected;
  the API token is the trust anchor).
- `EFESTOAI_NODE_ID` is literal (`h100-nvl`): changing it disables the
  EfestoAI live panel (everything else works).

Docs: [README](https://github.com/xcesco/efestoai-h100-qwen4) ·
[architecture](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/architecture.md) ·
[config](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/config.md) ·
[benchmark history](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/benchmark-history.en.md) ·
[checkpoint](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)

---

<a id="italiano"></a>

**IT** — prima release pubblica della distribuzione containerizzata
H100-only di Perence Qwen4-35B-A3B: un'immagine Docker, un container,
un comando.

- **Modello**: checkpoint Qwen4-35B-A3B **H8 FP8** con **DFlash2**
  integrato (nome servito `qwen4`).
- **Motore**: Perence `a2c1e65` + patch H100 NVL.
- **Immagine**: `xcesco/efestoai-h100-qwen4:1.0.0` @
  `sha256:26a87ad6…` (linux/amd64; 1,57 GiB compressa / 2,46 GiB
  estratta). Nessun peso nell'immagine: il checkpoint H8 da 78,7 GB
  viene scaricato da Hugging Face e montato in sola lettura.
- **API**: OpenAI-compatible (streaming, usage, tool calling, immagini,
  `enable_thinking`), gateway TLS :8000, chiave API Bearer (0600,
  hot-reload, rotazione), `/health` pubblico, console `/ui/`.
- **Preset validato**: 4 slot, pool KV condiviso 1.048.576 token
  (262.144/slot), KV FP8, DFlash2 auto, vision on. ≈ 47 GiB VRAM,
  ≥ 48 GiB RAM.

Installazione:

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

L'installer verifica piattaforma (x86_64 + H100), Docker, compose v2,
driver, RAM, VRAM, disco e porta; pinna l'immagine per digest;
scarica e checksumma il checkpoint; porta il servizio su healthy e
esegue uno smoke test. Aggiornamento, riconfigurazione, rotazione
chiave e rollback: `install.sh --update / --configure /
--rotate-token` (idempotente, impostazioni e chiave preservate).

Benchmark (protocollo Jetson AI Lab congelato, 3 repliche, 0 errori):
mediane tok/s in output — SPEED-Bench summarization 679,8/964,4/1.336,3/
1.360,0 (C1–C8), writing 574,0/827,4/1.144,0/1.161,2, throughput
406,6/405,6/567,8/521,4. TTFT p50 29–41 ms a C1–C4 (a C8 il pool a 4
slot cola: C4 è il punto di saturazione). Accettazione DFlash2 66–76%.
Contesto lungo C1: 584 tok/s @32k, 419–432 @255k. Cold boot al ready:
**4,2 s**. Raw:
[`benchmarks/results/release-1.0.0/`](https://github.com/xcesco/efestoai-h100-qwen4/tree/master/benchmarks/results/release-1.0.0).

Limitazioni: H100-only; `/v1/messages` assente (Claude Code richiede un
proxy); TLS self-signed rigenerato a ogni avvio; `EFESTOAI_NODE_ID`
letterale (`h100-nvl`).

Docs: [README.it](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/README.it.md) ·
[architettura](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/architecture.md) ·
[configurazione](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/config.md) ·
[storia benchmark](https://github.com/xcesco/efestoai-h100-qwen4/blob/master/docs/benchmark-history.it.md) ·
[checkpoint](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2)