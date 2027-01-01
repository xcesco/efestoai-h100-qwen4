# Configurazione — efestoai-h100-qwen4

Due sezioni di variabili (template: [`.env.example`](../.env.example)):

- **`EFESTOAI_*`** — deployment (installer-managed; nel checkout repo sono
  override opzionali: il compose radice degrada ai default integrati).
- **`PERENCE_*`** — motore (letti da `scripts/container-entrypoint.sh`).

La fonte autorevole di runtime è `.env` (scritto da `install.sh`) +
`docker-compose.yml` + `install-manifest.json`. Il profilo production
validato è documentato in [`configs/engine-defaults.yaml`](../configs/engine-defaults.yaml).

## Variabili di deployment (`EFESTOAI_*`)

| Variabile | Default | Significato |
|---|---|---|
| `EFESTOAI_PROJECT_NAME` | `efestoai-qwen4` | nome progetto Compose (install parallele) |
| `EFESTOAI_CONTAINER_NAME` | `efestoai-qwen4` | nome container |
| `EFESTOAI_IMAGE` | `xcesco/efestoai-h100-qwen4:1.0.0` | immagine; l'installer pinna `:<version>@sha256:<digest>` |
| `EFESTOAI_BIND` | `0.0.0.0` | bind host del gateway (`127.0.0.1` = solo locale) |
| `EFESTOAI_PORT` | `8000` | porta host (HTTP/HTTPS) |
| `EFESTOAI_PROTOCOL` | `http` | protocollo gateway (immagine compatibile; 1.0.1 resta HTTPS) |
| `EFESTOAI_PROXY_HTTPS` | `0` | impostare a 1 solo dietro reverse proxy TLS fidato e isolato |
| `EFESTOAI_MODELS_DIR` | `./models` | directory pesi host → `/models:ro` |
| `EFESTOAI_SECRETS_DIR` | `./secrets` | directory segreti host → `/run/secrets:ro` |
| `EFESTOAI_RESTART_POLICY` | `unless-stopped` | restart policy |
| `EFESTOAI_UID` / `EFESTOAI_GID` | uid/gid installatore | utente del container (rende leggibile la chiave 0600) |
| `EFESTOAI_MODEL_ALIAS` | `qwen4` | alias modello su ogni superficie API (`--served-name`) |
| `EFESTOAI_NODE_ID` | `h100-nvl` | node id backend monitoring + pannello live (**letterale**: cambiarlo disattiva il pannello EfestoAI, il resto funziona) |
| `EFESTOAI_HEALTH_INTERVAL` | `60s` | intervallo healthcheck |
| `EFESTOAI_HEALTH_TIMEOUT` | `10s` | timeout singola probe |
| `EFESTOAI_HEALTH_RETRIES` | `5` | retry prima di unhealthy |
| `EFESTOAI_HEALTH_START_PERIOD` | `900s` | grace period del cold load (stringgere solo su misura) |
| `NVIDIA_VISIBLE_DEVICES` | `all` | selezione GPU |
| `NVIDIA_DRIVER_CAPABILITIES` | `compute,utility` | compute = motore; utility = NVML (probe/live) |

## Variabili del motore (`PERENCE_*`)

| Variabile | Default | Significato |
|---|---|---|
| `PERENCE_PORT` | `18000` | porta motore **dentro** il container (loopback only; mai pubblicata) |
| `PERENCE_SLOTS` | `4` | contesti KV paralleli (1..=256) |
| `PERENCE_CAPACITY` | `1048576` | capacità KV **totale** (vedi geometria sotto) |
| `PERENCE_KV_DTYPE` | `fp8` | dtype cache attenzione: `fp8` (E4M3) \| `bf16` |
| `PERENCE_DRAFT` | _vuoto_ | speculative decoding: vuoto/assente = auto (DFlash2 integrato); `0` = off; `1..7` = profondità proposal fissa |
| `PERENCE_EXTRA_ARGS` | _vuoto_ | escape hatch: flag engine non mappati (word-split, last wins), es. `--no-graphs --prefixes 8` |

Invocazione effettiva (da `engine.sh`, verbatim dallo stack unificato):

```
/opt/perence-h100 /models/qwen.h8 /models/tokenizer \
  --host 127.0.0.1 --port 18000 \
  --slots 4 --capacity 1048576 --kv-dtype fp8 --timings \
  --served-name qwen4
```

## Geometria KV (verificata nel codice motore, `cache.rs`)

- `PAGE = 256` token; `LIMIT = 1.048.576` token (2²⁰).
- `--capacity N` è il **pool KV paged TOTALE** (`capacity/PAGE` pagine,
  **condiviso da tutti gli slot** — `Pool::reserve`; su Hopper viene
  aggiunta una coda speculativa di 64 pagine quando
  `capacity == LIMIT && slots > 1`) **e** il limite di contesto per
  richiesta (`max_seq_len`).
- Fair-share con tutti gli slot occupati: `N / slots` → 1.048.576/4 =
  **262.144 token per sessione** al preset validato.
- Validazione: slots 1..=256; capacity multiplo di 256 in
  `[slots·256, 1.048.576]`.
- VRAM misurata (slots 4 / capacity 1.048.576 / KV fp8): pesi 36,03 +
  KV 10,33 + indice 0,63 ≈ **47 GiB** riservati (log `ready` del motore +
  nvidia-smi). La tabella PLE n-gram (38,15 GiB) è **host-resident**
  (mmap) — minimo 48 GiB RAM.

## Chiave API (ciclo di vita)

- Generazione: `openssl rand -hex 32` → `secrets/api-key` (0600),
  mostrata **una volta** (solo su tty interattivo).
- Mount: directory `secrets/` → `/run/secrets:ro` (rename atomico-safe);
  `TOKEN_FILE=/run/secrets/api-key`.
- Hot-reload: `auth.py` rilegge il file a ogni modifica (mtime) — la
  rotazione **non** richiede restart.
- Aggiornamento: la chiave esistente è **preservata** (mai ri-mostrata);
  `--rotate-token` genera una chiave nuova; `--api-key-file` /
  `--api-key-stdin` per importi esterni.
- Igiene: mai in repo, log, `docker inspect` o argv dei figli
  (`scripts/test-security.sh` lo verifica).

## Healthcheck e readiness

`gateway-transport health` (dentro il container; 1.0.1 usa la probe HTTPS): il
motore bindinga `:18000` solo dopo caricamento pesi + graph capture,
quindi `/health` (passthrough nginx non autenticato) è il segnale di
readiness dell'intero servizio. `start_period` default 900s copre il cold
load; va stringito solo su misura della finestra H100 (cold-load time
misurato → `benchmarks/results/`).

## Porte e rete

| Porto | Chi lo binds | Pubblicata |
|---|---|---|
| 8000 (HTTP/HTTPS) | nginx (gateway) | **sì** (`EFESTOAI_BIND:EFESTOAI_PORT`) |
| 18000 | perence-h100 | no (loopback container) |
| 9100 | auth.py | no |
| 7777 | perence-hub | no |
| 7788 | perence-probe | no |

## Trasporto del gateway (immagine compatibile, non ancora pubblicata)

L'installer memorizza il protocollo in `secrets/gateway-protocol`, letto
anche a ogni avvio del container; `EFESTOAI_PROTOCOL` è il default
quando il file non esiste. Usare `--reconfigure --http` o
`--reconfigure --https` per modificare una installazione compatibile.
Il certificato e la chiave PEM persistono in `secrets/tls/` (0600);
`--tls-cert` e `--tls-key` importano una coppia propria. Il certificato
deve essere valido e corrispondere alla chiave; il client deve inoltre
verificare la catena e il nome DNS/IP. Per un nuovo certificato
self-signed, specificare `--tls-hostname` con il nome del server.
Non usare HTTP su reti non fidate: token, prompt e risposte sono in chiaro.

Dietro un reverse proxy che termina TLS, configurare il gateway HTTP con
bind loopback o rete privata esclusivamente accessibile al proxy e
`EFESTOAI_PROXY_HTTPS=1` nel .env, quindi ricreare il container per
applicare la variabile. Il proxy deve inoltrare /v1, /ui e /health,
preservare Authorization e supportare SSE e WebSocket. La variabile
abilita cookie Secure; non usare questo modo per accesso HTTP diretto.
Il gateway non si fida di header di forwarding arbitrari del client.

Per la prima migrazione da 1.0.1 utilizzare `--update --http` dopo la
pubblicazione dell'immagine compatibile; richiede una ricreazione del
container. Le successive riconfigurazioni del solo trasporto ricaricano
nginx senza ricreare il container. Le sessioni UI HTTP/HTTPS sono separate.
