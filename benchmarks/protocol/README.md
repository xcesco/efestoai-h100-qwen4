# Protocollo benchmark Jetson AI Lab — EfestoAI H100 Qwen4

**Italiano** · [English](README.en.md)

Client unico `benchmarks/runner/h100_bench.py` (stdlib Python 3, nessun
container, nessun `vllm bench serve`) contro il gateway del servizio:
API OpenAI-compat su porta 8000 in HTTPS self-signed, Bearer key obbligatoria.
Stesso calendario di richieste, stesse definizioni di metriche e stessa
post-elaborazione del protocollo Thor (`xcesco/efestoai-thor-qwen4`,
`jetson-ai-lab-protocol-T01` del 2026-12-27): methodologia NVIDIA
genai-benchmarking + skill `jetson-llm-benchmark` + dataset SPEED-Bench
congelati, adattati agli endpoint del motore Perence su H100.

## Adattamento H100 (endpoint verificati live, 2026-12-31)

- **Solo `/v1/chat/completions`**: il motore Perence non espone
  `/v1/completions` né `/v1/messages` (404 documentati). La suite
  `throughput` viaggia quindi sul chat endpoint con terminazione NATURALE
  e cap `max_tokens` (default 128): `ignore_eos` non esiste su questo
  motore. `completion_tokens` e `finish_reason` reali sono registrati per
  richiesta (divergenza dichiarata dal client Thor, dove la suite
  throughput usava `/v1/completions` + `ignore_eos`).
- **Reasoning**: il modello DFlash2 ragiona; i delta `reasoning_content`
  contano come delta (TTFT/ITL = primo delta di QUALSIASI tipo, stessa
  policy del client Thor).
- **TLS self-signed**: il gateway genera il certificato a ogni avvio;
  il client accetta `--insecure` (l'anchor di fiducia è il token API,
  non il certificato).
- **Concorrenza di distribuzione**: default C1/C2/C4/C8 (requisito §15);
  il protocollo completo Thor (C1+C8, 3 repliche) resta disponibile come
  knob `CONCURRENCY=1,8 REPLICATES=3`.

## Suite

| Suite | Endpoint | Input | Output | Richieste | Concorrenza | EOS |
|---|---|---|---|---|---|---|
| `throughput` | `/v1/chat/completions` | word-soup seeded ~2048 tok (target) | ≤128 (cap, naturale) | 50/replica | C1,C2,C4,C8 (default) | naturale |
| `speedbench/writing` | `/v1/chat/completions` | subset congelato (80) | ≤256 (cap, naturale) | 80/replica | C1,C2,C4,C8 | naturale |
| `speedbench/summarization` | `/v1/chat/completions` | subset congelato (80) | ≤256 (cap, naturale) | 80/replica | C1,C2,C4,C8 | naturale |
| `longctx` 32K/128K/255K | `/v1/chat/completions` | workload `longctx_*.json` | ≤64 (cap, naturale) | 2 probe/replica (cold+warm espliciti) | C1 | naturale |

Repliche: default 1 (`REPLICATES=3` per il protocollo completo). Warmup:
throughput 10 richieste (convenzione skill NVIDIA), speedbench 2; entrambi
registrati con `phase="warmup"` ed esclusi dalle statistiche. Seed 42,
temperature 0, timeout 600 s/request configurabile. I workload
(speedbench + throughput + longctx) sono gli STESSI file congelati del
protocollo Thor — checksum in `manifest.json`.

## Definizione metriche (vincolanti, invariate dal protocollo Thor)

- **Output tok/s** (suite) = token generati totali (campi `usage`) /
  durata della finestra (prima richiesta → ultima fine). Include TTFT:
  metrica di serving pratica, come nel tutorial NVIDIA.
- **TTFT** = invio richiesta → primo delta non vuoto.
- **ITL** = latenza inter-chunk (livello chunk: un chunk può portare più
  token — divergenza dichiarata dal per-token ITL di `vllm bench serve`).
- **TPOT** = (e2e − TTFT) / (completion_tokens − 1) per richiesta; è la
  stima di decode puro consentita.
- **E2E**, successi/errori, token reali (`usage`), `finish_reasons`,
  `cached_tokens`, `reasoning_tokens`.
- **Percentili (convenzione congelata)**: TTFT ha mean/p50/p95/p99;
  TPOT, ITL ed E2E hanno mean/p50/p99 — il p95 è calcolato solo per TTFT.
- I conteggi token vengono **sempre** dai campi `usage` (mai dal numero di
  eventi SSE); `stream_options.include_usage=true`.

## Risultati grezzi (schema JSONL, invariato)

`raw-results.jsonl`, una riga per record, `schema: 1`:

- `kind="request"`: `suite, subset, concurrency, replicate, phase
  (warmup|measure|probe-1|probe-2), index, status (ok|error), error,
  http_status, ttft_s, itls_s[], n_deltas, finish_reason, usage{...},
  e2e_s`.
- `kind="unit_summary"`: una per unità (suite × subset × concurrency ×
  replica) più `window_s, n_ok, n_error, output_tok_s, req_tok_s,
  total_completion_tokens, cached/reasoning totals, finish_reasons,
  usage_missing`; per longctx anche `workload_id` e `observed_cache`
  (cold/warm **osservato** via `cached_tokens`, mai assunto). Percentili
  per unità: `ttft_s` mean/p50/p95/p99; `tpot_s`/`itl_s`/`e2e_s`
  mean/p50/p99 (p95 solo TTFT).

Riepiloghi: `summary.json` (mediane per unità su repliche), `summary.csv`
(una riga per unità), `manifest.json` (protocollo + checksum workload +
ambiente; chiave API mascherata). `checkpoints.json` abilita il resume:
ri-eseguire lo stesso comando salta le unità completate (`--force` per
rifare tutto, `--no-resume` per ignorare).

## Lancio ripetibile

```bash
# campagna di distribuzione (C1,C2,C4,C8; detached + resumable)
make benchmark                     # RUN_ID/CONCURRENCY/REPLICATES/SUITES via env

# stato della campagna in corso/ultima
make benchmark-status RUN_ID=<run-id>

# equivalente, comando diretto (stesso output dir = resume)
python3 -I benchmarks/runner/h100_bench.py \
    --base-url https://127.0.0.1:8000 --insecure --model qwen4 \
    --key-file <install-dir>/secrets/api-key \
    --suites throughput,speedbench,longctx \
    --concurrency 1,2,4,8 --replicates 1 \
    --output-dir benchmarks/results/<run-id>

# test automatici del client (mock SSE, nessuna GPU)
python3 -m pytest tests/bench -v
```

Nessun segreto nel repository: chiave via env `EFESTOAI_API_KEY` /
`BENCH_API_KEY`, `--api-key` o `--key-file` (mai committata, mai nei log).

## Fonti NVIDIA congelate (provenienza: repo Thor, 2026-12-27)

Tutorial genai-benchmarking, pagina modello Qwen4-35B-A3B,
`NVIDIA-AI-IOT/jetson-ai-lab` (rev `1291c46b...`), skill `NVIDIA/skills`
`jetson-llm-benchmark` (rev `6082b69f...`), dataset `nvidia/SPEED-Bench`
(rev `9a5e0b3e...`) e `abisee/cnn_dailymail` (rev `96df5e68...`).
Checksum dei file congelati in `manifest.json`.
