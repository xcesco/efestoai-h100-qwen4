# Report finale — EfestoAI H100 Qwen4 1.0.0

Report interno (§19 del brief di distribuzione). Data: 2026-12-31.
Tutte le affermazioni derivano da output reali salvati nel repo
(`benchmarks/results/`) o da verifiche eseguite sulla finestra H100.

## Identità della release

| Campo | Valore |
|---|---|
| Versione | **1.0.0** (stabile; `latest` secondario, stesso digest) |
| Motore | Perence `a2c1e654cbb68da42ed0721670a873b5ea37ed44` (MIT) + `patches/h100-nvl` 0001 (accetta H100 NVL) + 0002 (`--served-name`) |
| Checkpoint | [EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2](https://huggingface.co/EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2) (public) @ `7cd460fbdcea06aad6ab7e54583e5f2d721c9a97` |
| Docker Hub | [xcesco/efestoai-h100-qwen4](https://hub.docker.com/r/xcesco/efestoai-h100-qwen4) — tag `1.0.0` (+`latest`) |
| Digest immagine | `sha256:26a87ad6d6062d289cc912d2f6ca162fba80410c1e8f116f7bf5038c8363db05` (manifest v2, linux/amd64, 19 layer) |
| Dimensioni immagine | 1,57 GiB compressa (blob registry) / 2,46 GiB estratta |
| GitHub release | https://github.com/xcesco/efestoai-h100-qwen4/releases/tag/1.0.0 (tag annotato → commit `236ed15`) |
| Licenze | repo Apache-2.0; Perence MIT; checkpoint base+drafter Apache-2.0 |

## Installazione (comando pubblico)

```bash
curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
```

## Configurazione default (preset validato)

- Served name `qwen4` (ogni superficie API), gateway TLS `:8000`
  self-signed, bind `0.0.0.0`, auth Bearer obbligatoria (chiave 0600,
  hot-reload, rotazione `--rotate-token`).
- Motore: 4 slot, capacità KV condivisa 1.048.576 token (fair-share
  262.144/slot), KV FP8 E4M3, DFlash2 auto, vision on, `--timings`.
- VRAM riservata 47 GiB (pesi 36,03 + KV 10,33 + indice 0,63; misurato
  slots 1/2/4/8: 46,98–47,01 GiB — pool KV byte-identico, spread =
  bookkeeping per-slot ~29 MB). RAM ≥ 48 GiB (PLE 38,15 GiB mmap).
- Disco: 88 GiB totali (pesi 73,32 + immagine 1,57+2,46 + headroom 10);
  l'installer verifica 83 GiB sul filesystem dei modelli.
- Healthcheck `curl -kfS https://127.0.0.1:8000/health`, 60s,
  start_period 900s (cold boot misurato 4,2 s → margine enorme).

## Test (tutti verdi, eseguiti sulla finestra H100)

| Suite | Esito |
|---|---|
| `test-api` (gateway live) | 18/18 |
| `test-security` (auth matrix + hardening container) | 14/14 |
| `test-multimodal` (vision + thinking) | 6/6 |
| `test-agentic` (tool calling multi-turno) | 10/10 |
| Installer suite (`tests/installer`) | 31/31 |
| Bench client suite (pytest, mock SSE) | 16 pass / 1 skip (pyarrow) |
| `ci-static` | 6/6 |
| `check-installer` | 7/7 |
| `verify-pins --remote` | 12/12 |

Install test su directory pulita (`/data-raid0/.../release-test`):
preflight → download 78,7 GB da HF (sha256 + magic `PRCH8F01`) → pull
per digest → compose up → healthy → smoke (health/models/chat/streaming)
→ `--update` idempotente (chiave preservata) → `--rotate-token` (chiave
cambiata, hot-reload: nuovo 200 / vecchio 401) → `--check` rc 0.
Bug found & fixed durante la finestra: tmpfs `mode=1777` (crash-loop
non-root), `Mounts[].Mode` (docker compose v5), contratto `tc_has`
(file), `enable_thinking` nel test vision, quoting JSON nel test
agentic, quoting jq + `df` antenati + `have_tty` + `port_conflict`
nell'installer (8 commit).

## Benchmark vs baseline (criterio: nessuna regressione)

Campagna `release-1.0.0` (protocollo Jetson AI Lab congelato, C1/C2/C4/C8
× 3 repliche × 50 richieste, **0 errori**; raw in
`benchmarks/results/release-1.0.0/`):

| Token/s in output (mediana) | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| SPEED-Bench · summarization | 679,8 | 964,4 | 1.336,3 | 1.360,0 |
| SPEED-Bench · writing | 574,0 | 827,4 | 1.144,0 | 1.161,2 |
| Prompt di throughput | 406,6 | 405,6 | 567,8 | 521,4 |

- TTFT p50 29–41 ms a C1–C4; a C8 il pool a 4 slot cola (661–909 ms):
  **C4 è il punto di saturazione** (C8 aggiunge attesa, non throughput).
- Accettazione DFlash2 (fase misurata): 75,2–76,1% summarization,
  66,4–67,6% writing, 65,3–67,1% throughput.
- Contesto lungo (C1): 584 tok/s @32k, 486–492 @131k, 419–432 @255k;
  TTFT 19–43 ms.
- Vs run di riferimento 2026-12-31 (C1 662,9 / C2 1.044,4 / C4 1.472,6
  tok/s totali): ogni carico pareggia o supera il riferimento entro la
  variazione run-to-run; cold boot 4,2 s al ready.
- A/B TARGET_CPU (`x86-64-v3` vs `native`, `ab-v3`/`ab-native`): ogni
  delta entro ±0,4% → **default resta `x86-64-v3`** (portabilità a
  parità di throughput; motore GPU-bound).

## Limitazioni note

- H100-only (x86_64 + Hopper sm_90a; l'installer rifiuta il resto).
- `/v1/messages` (Anthropic) assente → Claude Code richiede un proxy di
  traduzione; `/v1/completions` e `/v1/responses` → 404 documentati.
- TLS self-signed rigenerato a ogni avvio (avviso browser atteso; la
  fiducia è il token API).
- `EFESTOAI_NODE_ID` letterale (`h100-nvl`): cambiarlo disattiva il
  pannello EfestoAI live (il resto funziona).
- C8 measure coda sul preset a 4 slot (documentato; alzare
  `PERENCE_SLOTS` se serve — memoria ~invariata, pool condiviso).

## Stato del servizio H100 originale

Stack unificato **ripristinato e intatto**: 5 container Up
(gateway/auth/engine/dashboard/telemetry), engine ready `ready_s=3.15`,
GPU **54.195 MiB** = baseline pre-finestra (95.830 totali). Artifact
della finestra su H100: clone repo in `…/efestoai-h100-qwen4/dist`
(campagne + results), install test in `…/release-test` (container
stopped, 78,7 GB propri), checkpoint originale intatto in
`/data-raid0/models/perence/qwen4-35b-a3b/` (hardlink rilasciati).

## File e commit modificati (campagna di distribuzione)

26 commit su `master` (`c9f433c..236ed15`, tag `1.0.0`):

| Commit | Contenuto |
|---|---|
| `b367740`/`4e71fd7`/`c69a2f1` | pubblicazione HF (assets, private→public, sync manifest) |
| `c9f433c` | skeleton distribuzione |
| `16aa643` | Dockerfile, entrypoint single-container, compose, Makefile, .env.example |
| `5d266f0` | installer one-command + manifest release |
| `4172e15` | script operativi + suite gateway + suite installer |
| `3bfedcf`/`86be097` | runner benchmark + generatori + protocollo H100 + suite client |
| `dc16ae9` | README EN/IT, AGENTS.md, docs, profilo production |
| `3232dee`/`24b3856` | cleanup hostnames pubblici + re-pin; verify-pins pre-push |
| `ca6947a` | tmpfs mode=1777 (crash-loop non-root) + re-pin compose |
| `0e15229`/`595d187`/`29fa6f8`/`861b699` | fix suite test (contratti, Mode, thinking, quoting) |
| `1156dea` | risultati A/B TARGET_CPU + tabella docs |
| `5eda254` | label OCI upstream-revision (build-arg PERENCE_SHA) |
| `9ecb88c` | pin manifest release (digest, disk, slots memory) + re-pin |
| `82fa390` | risultati campagna + tabelle headline EN/IT + release notes |
| `129ee4f`/`19c2855`/`0c47dd9`/`f2a5a76`/`236ed15` | fix installer (jq, df, body release, tty, port) |

## Igiene finale

- Token temporanei cancellati (workstation `/tmp/opencode/{git-token,
  docker-token,git-creds}` + `/tmp/docker-token` su H100) — l'utente
  li ruota.
- Tag probe `probe-write-test` su Docker Hub: **lasciato** (49 B; il
  PAT non ha scope delete — da rimuovere dall'UI o con PAT nuovo).
- `verify-pins --remote` verde; `MANIFEST_SHA256` coesi con
  `install-manifest.json`; digest immagine pin-nato nello stesso commit
  del re-pin.