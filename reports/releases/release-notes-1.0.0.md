# Release notes — 1.0.0

**EfestoAI H100 Qwen4 1.0.0** — prima release pubblica della
distribuzione H100-only di Perence Qwen4.

Data: 2026-12-31 · Stato: pubblicata (immagine su Docker Hub, release
GitHub `1.0.0`; checklist [docs/release.md](../../docs/release.md)
completata).

## Contenuto

| Campo | Valore |
|---|---|
| Modello | Qwen4-35B-A3B **H8 FP8** + DFlash2 integrato (alias servito `qwen4`) |
| Motore | Perence `a2c1e654cbb68da42ed0721670a873b5ea37ed44` + `patches/h100-nvl` 0001/0002 |
| Checkpoint | [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2) @ `7cd460fbdcea06aad6ab7e54583e5f2d721c9a97` |
| Immagine | `xcesco/efestoai-h100-qwen4:1.0.0` @ `sha256:26a87ad6d6062d289cc912d2f6ca162fba80410c1e8f116f7bf5038c8363db05` (linux/amd64; 1,57 GiB compressa / 2,46 GiB estratta) |
| Piattaforma | NVIDIA H100 NVL/SXM/PCIe (Hopper sm_90a), x86_64, driver R580+ (CUDA 13) |
| Preset validato | 4 slot · capacità KV condivisa 1.048.576 token (262.144/slot) · KV FP8 · DFlash2 auto · vision on |
| VRAM riservata | ≈ 47 GiB (pesi 36,03 + KV 10,33 + indice 0,63) |
| RAM minima | 48 GiB (tabella PLE 38,15 GiB host-resident) |

## Installazione

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

## API

- OpenAI-compatible: `/v1/models`, `/v1/chat/completions` (streaming,
  usage, tool calling, immagini, `enable_thinking`).
- Gateway TLS self-signed `:8000`; chiave API Bearer obbligatoria
  (0600, hot-reload, rotazione `--rotate-token`); `/health` pubblico.
- Console `/ui/` (PerenceUI + pannello EfestoAI live, node `h100-nvl`).
- Gap documentati (404): `/v1/completions`, `/v1/messages`,
  `/v1/responses`.

## Benchmark

Campagna `release-1.0.0` (protocollo Jetson AI Lab congelato, C1/C2/C4/C8
× 3 repliche × 50 richieste, 0 errori — raw in
[`benchmarks/results/release-1.0.0/`](../../benchmarks/results/release-1.0.0/)):

| Token/s in output (mediana) | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679,8 | 964,4 | 1.336,3 | 1.360,0 |
| SPEED-Bench · writing | 574,0 | 827,4 | 1.144,0 | 1.161,2 |
| Prompt di throughput | 406,6 | 405,6 | 567,8 | 521,4 |

TTFT p50 29–41 ms a C1–C4 (a C8 il pool a 4 slot cola: 661–909 ms — C4
è il punto di saturazione). Accettazione DFlash2 66–76% per carico.
Contesto lungo C1: 584 tok/s @32k, 419–432 @255k. Dettagli e
confronto col run di riferimento 2026-12-31 (C1 662,9 / C2 1.044,4 /
C4 1.472,6 tok/s totali): [benchmark history](../../docs/benchmark-history.it.md)
· [EN](../../docs/benchmark-history.en.md).

A/B TARGET_CPU (`x86-64-v3` vs `native`): delta entro ±0,4% → default
`x86-64-v3` ([build-from-source](../../docs/build-from-source.md)).

## Issue risolte

_Questa release nasce dalla campagna di distribuzione (non da issue
GitHub individuali): skeleton+patches+gateway (`c9f433c`), Dockerfile/
entrypoint/composes (`16aa643`), installer+manifest (`5d266f0`),
script/test (`4172e15`), runner+protocollo (`3bfedcf`, `86be097`),
docs/README/AGENTS (`dc16ae9`), pin manifests (`3232dee`), verify-pins
pre-push (`24b3856`). Aggiungere qui le issue della milestone al primo
tracking su GitHub._

## Limitazioni note

- H100-only (nessun'altra architettura/GPU; l'installer rifiuta).
- `/v1/messages` assente → Claude Code richiede un proxy di traduzione.
- Certificato TLS self-signed rigenerato a ogni avvio (avviso browser
  atteso; la fiducia è il token API).
- `EFESTOAI_NODE_ID` è letterale (`h100-nvl`): cambiarlo disattiva il
  pannello EfestoAI live (il resto funziona).
- Cold-load misurato: **4,2 s al ready** (pesi in page cache); lo
  `start_period` healthcheck di 900 s copre largamente anche il cold
  load da disco (78,7 GB mmap).
- Campagna a 4 slot: C8 in coda (TTFT ~0,7–0,9 s) — per code più
  profonde alzare `PERENCE_SLOTS` (memoria ~invariata: il pool KV è
  condiviso).
