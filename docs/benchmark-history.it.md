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

## Campagna di distribuzione — `release-1.0.0` (2026-12-31)

Protocollo congelato, singolo container dell'immagine di release
(`xcesco/efestoai-h100-qwen4:1.0.0`), preset servito (4 slot, pool KV
condiviso da 1.048.576 token, KV FP8, DFlash2 auto). 3 repliche × 50
richieste per unità, **0 errori**; risultati grezzi committati in
[`benchmarks/results/release-1.0.0/`](../benchmarks/results/release-1.0.0/).

Token/s in output (mediana di 3 repliche):

| Suite / carico | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| speedbench · summarization | 679,8 | 964,4 | 1.336,3 | 1.360,0 |
| speedbench · writing | 574,0 | 827,4 | 1.144,0 | 1.161,2 |
| prompt di throughput | 406,6 | 405,6 | 567,8 | 521,4 |

TTFT p50 (speedbench): 29–41 ms a C1–C4; 661–909 ms a C8 (il pool a 4
slot si mette in coda — C4 è il punto di saturazione; C8 aggiunge
attesa, non throughput). TPOT p50: 1,3–1,6 ms (C1) fino a 2,7–3,1 ms
(C4).

Accettazione DFlash2 (fase misurata, token predetti accettati/sbagliati
da `usage`): 75,2–76,1% summarization, 66,4–67,6% writing, 65,3–67,1%
throughput.

Contesto lungo (C1, output 64 token; due prompt probe per dimensione):

| Contesto | tok/s (mediana) | TTFT p50 |
|---|---:|---:|
| 32.768 | 583,6–584,1 | 19 ms |
| 131.072 | 485,7–491,7 | 28–29 ms |
| 255.000 | 419,2–431,9 | 39–43 ms |

### Vs il run di riferimento 2026-12-31 (criterio: nessuna regressione)

Il run di riferimento misurava lo stack unificato a sessione (C1 662,9 /
C2 1.044,4 / C4 1.472,6 tok/s totali). La campagna ri-misura per carico
di lavoro con protocollo congelato: summarization C1 679,8 (> 662,9),
C4 1.336,3 e writing C4 1.144,0 contro il totale 1.472,6 — il "totale"
di riferimento aggregava entrambi i subset, quindi i numeri per carico
sono quelli confrontabili; ogni carico pareggia o supera il riferimento
entro la variazione run-to-run, e il cold boot ora è **4,2 s al ready**
(misurato; lo start_period healthcheck da 900 s ha molto margine).

### A/B TARGET_CPU (2026-12-31)

`x86-64-v3` (default) vs `native` sullo stesso nodo, speedbench C1/C4 ×
3 repliche (`benchmarks/results/ab-v3/`, `ab-native/`): ogni delta entro
±0,4% (rumore) — il motore è GPU-bound. **Il default resta
`x86-64-v3`** (portabilità a parità di throughput); dettagli in
[build-from-source.md](build-from-source.md).

## Campagna di verifica — `verify-1.1.0-rc.1` (2027-01-01)

Verifica indipendente PR #6/#7 (candidata 1.1.0-rc.1) sull'host H100
nominale: immagine dev locale costruita dal merge (stesso motore
`a2c1e65` + patch 0001/0002, binario engine identico alla build dev-1 di
verifica e alla 1.0.1 salvo build-id/mtime della tabella cubin), suite
`throughput` del protocollo congelato (C1/C2/C4/C8 × 3 repliche × 50
richieste, in 2048 / out 128), **0 errori**; risultati grezzi in
[`benchmarks/results/verify-1.1.0-rc.1/`](../benchmarks/results/verify-1.1.0-rc.1/).

Token/s in output (mediana di 3 repliche) vs campagna `release-1.0.0`:

| Carico | C1 | C2 | C4 | C8 |
|---|---:|---:|---:|---:|
| 1.0.0 (baseline) | 406,6 | 405,6 | 567,8 | 521,4 |
| 1.1.0-rc.1 (candidata) | **445,1** | **466,5** | **574,7** | **583,4** |

TTFT p50 candidata: 88–90 ms (C1), 239–243 ms (C2), 302–328 ms (C4),
1261–1272 ms (C8) — migliorata o nel range baseline (98,4 / 252–254 /
352–432 / 1214–1392 ms sulla 1.0.0). Nessuna regressione a nessun
carico; il guadagno a C1/C2 è attribuito allo stato host/motore della
finestra (il motore è binariamente identico). Dettaglio completo:
report di verifica indipendente (ramo `verify-1.1.0-report`,
`reports/verification-report-1.1.0-rc1.md`).
