# Architettura — efestoai-h100-qwen4

Distribuzione **H100-only** (linux/amd64, Hopper `sm_90a`) del motore
Perence per Qwen4-35B-A3B H8 FP8 con DFlash2 integrato: un'immagine
Docker, un container, un processo supervisore. Questo documento descrive
l'architettura a runtime; la guida pratica è in [config.md](config.md) e la
procedura di build in [build-from-source.md](build-from-source.md).

> Architettura del prossimo gateway compatibile; la release 1.0.1 mantiene TLS temporaneo.

## Panoramica

```
host
 └── container efestoai-qwen4 (read_only rootfs, cap_drop ALL,
 │    no-new-privileges, user uid:gid, restart unless-stopped, init:true)
 │    │
 │    ├── container-entrypoint.sh   supervisore (wait -n: il primo figlio
 │    │                             che esce abbatte gli altri)
 │    ├── nginx :8000 (HTTP/HTTPS)         gateway pubblico — UNICO porto EXPOSE
 │    │    ├── /health              passthrough non autenticato (liveness)
 │    │    ├── /v1/*  auth_request → auth.py :9100 → engine :18000
 │    │    └── /ui/*  auth_request → auth.py :9100 → hub :7777
 │    ├── auth.py :9100             Bearer token da TOKEN_FILE
 │    │                             (/run/secrets/api-key, hot-reload su
 │    │                             mtime — rotazione senza restart)
 │    ├── perence-h100 :18000       motore (loopback ONLY dentro il
 │    │                             container; mai pubblicato)
 │    ├── engine.sh                  wrapper capture: stderr/stdout del
 │    │                             motore → /events/{steps,current}
 │    ├── perence-probe :7788       telemetria NVML + tail /events
 │    ├── perence-hub :7777         backend console + WebSocket node
 │    │                             (h100-nvl=ws://127.0.0.1:7788/ws)
 │    ├── PerenceUI (web dist)      console Svelte servita da nginx /ui/
 │    │                             + pannello EfestoAI live
 │    └── live.py                    /events + NVML → /web/efesto/live.json
 │                                  (servito da nginx /ui/efesto/live.json)
 │
 └── mount:
     ├── <models-dir>  → /models       :ro  (qwen.h8 + tokenizer/)
     ├── <secrets-dir> → /run/secrets  :ro  (api-key, gateway-protocol, tls/)
     └── tmpfs: /tmp /events /feed /runs /web/efesto
```

È la stessa topologia dello **stack unificato** H100 (5 container:
gateway, auth, engine, dashboard, telemetry — fonte autorevole per
gateway e compose, `unified/compose.yaml` + `unified/serve.sh`),
consolidata in **un solo container**: stessi sei processi, stessi mount,
stessa gerarchia di rete (tutto su loopback interno tranne il gateway
:8000), stesso `engine.sh` verbatim.

## Flusso dei dati

1. **Client → nginx :8000** (HTTP default, HTTPS opzionale con
   certificato persistente): `auth_request` verso auth.py; solo `/health` passa senza
   chiave.
2. **auth.py** valida il Bearer token confrontandolo col contenuto di
   `TOKEN_FILE` (riletto a ogni modifica del file — la rotazione della
   chiave è hot, senza riavvio) e inoltra a engine (`/v1/*`) o hub
   (`/ui/*`).
3. **Il motore** (`/opt/perence-h100`, path hardcoded in `engine.sh`)
   serve `/v1/models` e `/v1/chat/completions` (streaming SSE, usage,
   tools, immagini, `enable_thinking`; alias `qwen4` via `--served-name`,
   patch 0002). Il peso vive in `/models/qwen.h8` (mmap `:ro`); la tabella
   PLE n-gram (38,15 GiB) sta in RAM host.
4. **Telemetria**: stdout/stderr del motore → `engine.sh` →
   `/events/{steps,current}` → auth.py relay → `/feed/usage.log` →
   perence-probe (tail + NVML) → perence-hub → console `/ui/`;
   live.py scrive `/web/efesto/live.json` (pannello EfestoAI, node id
   letterale `h100-nvl` incorporato nel build del UI patch).
5. **Healthcheck** Docker: `gateway-transport health`
   (60s interval, start_period 900s default): il motore bindinga :18000
   solo dopo caricamento pesi + graph capture → `/health` è il segnale di
   readiness dell'intero servizio.

## Supervisione e ciclo di vita

- `container-entrypoint.sh` avvia i sei processi in background e usa
  `wait -n`: il **primo** processo che esce (motore OOM-killed, hub
  crashato, …) fa terminate gli altri e il container esce →
  `restart: unless-stopped` ripristina l'intero servizio.
- `init: true` (Compose) fa da reap dei zombie.
- Il certificato TLS è persistente in `/run/secrets/tls/`; il client
  verifica la catena e il nome del certificato oltre al token API.
  Il cambio HTTP/HTTPS ricarica nginx mediante `gateway-transport`;
  la prima migrazione da 1.0.1 richiede una ricreazione.
- La chiave API non arriva mai al motore, agli argv dei figli o a
  `docker inspect`: sta solo nel file 0600 montato `:ro` e nel fd di
  auth.py.

## Superficie API (verificata live, 2026-12-31)

| Endpoint | Esito |
|---|---|
| `GET /health` | 200, non autenticato |
| `GET /v1/models` | 200 con chiave; alias `qwen4` |
| `POST /v1/chat/completions` | 200: streaming, `stream_options.usage`, tools + `tool_choice`, immagini `image_url`, `enable_thinking` (delta `reasoning_content`) |
| `GET /v1/realtime`, `/v1/ws`, `/v1/prewarm`, `/v1/cache/run/{run}` | engine: presenti (non pubblicati dal gateway test) |
| `POST /v1/completions`, `/v1/messages`, `/v1/responses` | **404** (gap documentati del motore) |

## Immagine (quattro stage, tutti `--platform=linux/amd64`)

1. **builder**: `nvidia/cuda:13.0.2-devel-ubuntu22.04` (digest pinnato) +
   Rust 1.101.0 pinnato; applica `patches/h100-nvl/*.patch` sul submodule
   `upstream/perence` (`a2c1e65`); `cargo build --release --locked
   --features hopper` per `perence-h100` (+ `h100-pack`) e
   `perence-hub`/`perence-probe`. Nessuna GPU richiesta in build.
2. **web**: `node:22-bookworm-slim` (digest pinnato); applica
   `patch-ui.py` + `dashboard-h100/` a PerenceUI (base `/ui/`, pannello
   live con node id incorporato) e builda la dist.
3. **runtime**: `nvidia/cuda:13.0.2-runtime-ubuntu22.04` (digest pinnato)
   + nginx + python3 + openssl; copia i quattro binari
   (`/opt/perence-h100`, `/opt/perence/{perence-hub,perence-probe,h100-pack}`),
   la web dist (`/web/`), i gateway script e l'entrypoint. **Nessun
   checkpoint, nessun tokenizer, nessun compilatore, nessuna cache.**
   Dalla 1.0.1 il runtime è potato: restano solo
   `libcudart`/`libcublas`/`libcublasLt` (chiusura `ldd` del motore;
   nient'altro nell'immagine usa CUDA) e via `cuda-compat`, header, CLI
   e docs dell'albero CUDA.
4. **publish**: `FROM scratch` + `COPY --from=runtime / /` — UN layer
   appiattito per il registry (lo stage runtime conserva i layer della
   base CUDA; senza questa copia il layer grande delle librerie resterebbe
   referenziato anche dopo il pruning). Ri-dichiara ENV/LABEL/ENTRYPOINT/
   EXPOSE con i valori dello stage runtime; `--target runtime` resta
   usabile per debugging.

I pin si muovono insieme e `scripts/verify-pins.sh` li controlla
(gitlink submodule == `ARG PERENCE_REF` == manifest; patch che applicano;
checksum manifest/compose; digest base image; `--remote` per verificare i
digest contro il registry).

## Sicurezza del container

| Controllo | Valore |
|---|---|
| Rootfs | `read_only: true`; scritture solo su tmpfs |
| Capabilities | `cap_drop: [ALL]` (nessuna capability aggiunta) |
| seccomp/Apparmor | `no-new-privileges:true` |
| Utente | `uid:gid` dell'installatore (la chiave 0600 è leggibile) |
| Mount | models `:ro`, secrets `:ro`, tmpfs per lo stato |
| Log | json-file 20m × 3 (rotazione) |
| Chiave API | file 0600, mai in env/argv/inspect/log |
| Porte pubblicate | solo gateway :8000 (engine/hub/probe/auth su loopback interno) |

## Riferimenti

- [config.md](config.md) — tutte le variabili e la geometria KV.
- [build-from-source.md](build-from-source.md) — build, pin, TARGET_CPU.
- [checkpoint-h8.md](checkpoint-h8.md) — formato H8 e provenienza.
- [release.md](release.md) — checklist di release e re-pin.
- `scripts/container-entrypoint.sh`, `scripts/gateway/` — sorgenti
  dell'architettura a runtime.
