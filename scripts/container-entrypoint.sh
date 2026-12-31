#!/usr/bin/env bash
# EfestoAI H100 Qwen4 — single-container entrypoint.
#
# One image, one service: the engine (perence-h100), the API gateway
# (nginx + auth), the monitoring backend (perence-probe + perence-hub +
# PerenceUI) and the live telemetry writer (live.py) run as supervised
# children of this script — the same six processes the H100 unified stack
# spread across five containers (compose.yaml in unified/), consolidated
# here. The first child to exit tears the others down and the container
# exits, so `restart: unless-stopped` recovers the whole service;
# `init: true` in Compose reaps zombies.
#
# The engine invocation mirrors the unified stack exactly:
#   engine.sh (stderr capture -> /events) exec /opt/perence-h100
#     <qwen.h8> <tokenizer-dir> --host 127.0.0.1 --port 18000
#     --slots N --capacity N --kv-dtype fp8 --timings [--served-name qwen4]
# Engine arguments are built from the environment; the API key stays in a
# mounted 0600 file read by auth.py and never reaches the engine, the
# children's argv or `docker inspect`.
set -euo pipefail

# The UI patch (scripts/gateway/dashboard-h100/patch.py) and the login page
# key the EfestoAI live panel on the literal node id "h100-nvl" — changing
# EFESTOAI_NODE_ID disables that panel (the rest keeps working).
NODE_ID="${EFESTOAI_NODE_ID:-h100-nvl}"
ENGINE_PORT="${PERENCE_PORT:-18000}"
ALIAS="${EFESTOAI_MODEL_ALIAS:-qwen4}"
TOKEN_FILE="${TOKEN_FILE:-/run/secrets/api-key}"

log() { printf '%s [entrypoint] %s\n' "$(date -u +%FT%TZ)" "$*" >&2; }

# ----------------------------------------------------------------- model
MODEL="${EFESTOAI_MODEL_FILE:-/models/qwen.h8}"
TOKENIZER="${EFESTOAI_TOKENIZER_DIR:-/models/tokenizer}"
[[ -s "$MODEL" ]] || { log "FATAL: checkpoint not found at $MODEL (mount the models directory read-only at /models)"; exit 1; }
[[ -s "$TOKENIZER/tiktoken.model" && -s "$TOKENIZER/tokenizer_config.json" ]] \
    || { log "FATAL: tokenizer incomplete at $TOKENIZER (need tiktoken.model + tokenizer_config.json)"; exit 1; }
[[ -r "$TOKEN_FILE" ]] || { log "FATAL: API key not readable at $TOKEN_FILE (mount the secrets directory read-only)"; exit 1; }

# ------------------------------------------------------------ TLS (nginx)
# The unified stack generated secrets/server.{crt,key} in prepare.sh; here
# /tls is a tmpfs mount and the certificate is generated on every container
# start (self-signed — browsers warn by design; the API uses the bearer
# token, not the certificate, for trust).
if [[ ! -s /tls/server.crt || ! -s /tls/server.key ]]; then
    log "generating self-signed TLS certificate for /tls"
    openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 3650 \
        -keyout /tls/server.key -out /tls/server.crt \
        -subj "/CN=efestoai-h100-qwen4" >/dev/null 2>&1
fi
[[ -s /tls/server.crt && -s /tls/server.key ]] || { log "FATAL: TLS certificate generation failed"; exit 1; }

# -------------------------------------------------------- engine arguments
ENGINE_ARGS=(
    "$MODEL" "$TOKENIZER"
    --host 127.0.0.1 --port "$ENGINE_PORT"
    --slots "${PERENCE_SLOTS:-4}"
    --capacity "${PERENCE_CAPACITY:-1048576}"
    --kv-dtype "${PERENCE_KV_DTYPE:-fp8}"
    --served-name "$ALIAS"
    --timings
)
# Speculative decoding: --draft N (0 = off, 1..7 proposals; unset = engine
# auto — the H8 checkpoint carries DFlash2 integrated, auto is the default
# of the validated baseline).
if [[ -n "${PERENCE_DRAFT:-}" ]]; then
    ENGINE_ARGS+=(--draft "$PERENCE_DRAFT")
fi
# Escape hatch for engine flags not mapped above (word-split, last wins).
if [[ -n "${PERENCE_EXTRA_ARGS:-}" ]]; then
    # shellcheck disable=SC2206
    ENGINE_ARGS+=(${PERENCE_EXTRA_ARGS})
fi

mkdir -p /events /feed /runs /web/efesto 2>/dev/null || true

# ------------------------------------------------------------- children
# Same order and flags as unified/serve.sh + unified/compose.yaml:
#   probe:  --node-id <id> --bind 127.0.0.1:7788 --hz 5 --no-shm
#           --log-file /feed/usage.log
#   hub:    serve --bind 127.0.0.1:7777 --ui-dir /web --runs-dir /runs
#           --node <id>=ws://127.0.0.1:7788/ws
#   auth:   python3 /auth.py            (reads TOKEN_FILE, relays events
#           -> /feed/usage.log, serves the login page on :9100)
#   live:   python3 /live.py /events /web/efesto   (NVML + timings ->
#           live.json consumed by the EfestoAI live panel)
#   engine: bash /engine.sh <args>      (capture -> /events/{steps,current})
#   nginx:  daemon off;                 (TLS :8000, auth_request, /ui/,
#           /v1/ -> engine, /health passthrough)
PIDS=()
start() { log "starting: $*"; "$@" & PIDS+=($!); }

start /opt/perence/perence-probe \
    --node-id "$NODE_ID" --bind 127.0.0.1:7788 --hz 5 --no-shm \
    --log-file /feed/usage.log
start /opt/perence/perence-hub serve \
    --bind 127.0.0.1:7777 --ui-dir /web --runs-dir /runs \
    --node "$NODE_ID=ws://127.0.0.1:7788/ws"
start python3 -Bu /auth.py
start env SLOTS="${PERENCE_SLOTS:-4}" python3 -Bu /live.py /events /web/efesto
start bash /engine.sh "${ENGINE_ARGS[@]}"
start nginx -g "daemon off;"

# ----------------------------------------------------------- supervision
shutdown() {
    local rc="${1:-0}"
    trap - TERM INT EXIT
    log "shutting down (rc=$rc)"
    kill "${PIDS[@]}" 2>/dev/null || true
    wait 2>/dev/null || true
    exit "$rc"
}
trap 'shutdown 0' TERM INT

log "supervising ${#PIDS[@]} processes (alias=$ALIAS slots=${PERENCE_SLOTS:-4} capacity=${PERENCE_CAPACITY:-1048576} kv=${PERENCE_KV_DTYPE:-fp8} draft=${PERENCE_DRAFT:-auto} node=$NODE_ID)"
wait -n
# A child exited: report which, tear down the rest, let the restart policy
# bring the service back.
for i in "${!PIDS[@]}"; do
    if ! kill -0 "${PIDS[$i]}" 2>/dev/null; then
        log "child $i (pid ${PIDS[$i]}) exited — tearing down the rest"
        shutdown 1
    fi
done
shutdown 1