# Storia benchmark — EfestoAI H100 Qwen4

[English](benchmark-history.en.md) · **Italiano**

## Run di riferimento — 2026-12-31 (H100 NVL 96 GB)

Configurazione servita: 4 slot, pool KV condiviso da 1.048.576 token, KV
cache FP8, DFlash2 auto. Misurato sullo stack unificato del nodo di
riferimento (stesso build del motore — Perence `a2c1e65` +
`patches/h100-nvl` — e stesso checkpoint H8 della distribuzione). Driver
580.178.04, CUDA 13.0.2.

| Concorrenza | Totale tok/s | TTFT p50 | Accettazione DFlash2 | Speedup speculativo |
|---|---:|---:|---:|---:|
| 1 | 662,9 | 12,5 ms | 72,3% | 1,00x |
| 2 | 1.044,4 | 11,8 ms | 73,4% | 1,58x |
| 4 | 1.472,6 | 15,6 ms | 73,4% | 2,22x |

Provenienza: misura di sessione sul nodo di riferimento (raw output
sull'host); la campagna di distribuzione ri-misura con il protocollo
congelato e salva i risultati grezzi in `benchmarks/results/<run-id>/`.

## Risultati upstream pubblicati (Perence, H100 SXM 80 GB)

Dal [README Perence](https://github.com/PcificLtd/perence)
(H100 a 700 W, Qwen4-35B-A3B FP8 + DFlash2):

| Metrica | Valore |
|---|---:|
| Generazione singola risposta | **591,4 tok/s** |
| Su 64 richieste | **5.271,7 tok/s** |
| READY (modello preparato in memoria host) | **1,364 s** |
| Posizioni token condivise | 1.048.576 |

## Provenienza del protocollo (Jetson AI Lab)

Il protocollo benchmark della distribuzione è il
`jetson-ai-lab-protocol-T01` congelato del repo Thor (2026-12-27):
metodologia del tutorial NVIDIA genai-benchmarking, skill
`jetson-llm-benchmark`, workload congelati SPEED-Bench + CNN/DailyMail +
word-soup + long-context (checksum in
`benchmarks/protocol/manifest.json`), seed 42, temperature 0, conteggi
token da `usage`, warmup escluso, percentili secondo la convenzione
congelata. L'adattamento H100 (endpoint solo chat, terminazione naturale,
TLS self-signed) è documentato in
[`benchmarks/protocol/README.md`](../benchmarks/protocol/README.md).

## Campagna di distribuzione — pendente

`release-1.0.0` (C1/C2/C4/C8, 3 repliche, protocollo congelato) gira
nella finestra H100; i risultati finiscono in
`benchmarks/results/release-1.0.0/` e sostituiscono la tabella del run di
riferimento come numeri di punta (criterio di accettazione: nessuna
regressione vs baseline 2026-12-31).
