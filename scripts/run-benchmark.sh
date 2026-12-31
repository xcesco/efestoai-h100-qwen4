#!/usr/bin/env bash
# run-benchmark.sh — launch a Jetson-protocol benchmark campaign against the
# running service (make benchmark). Detached + resumable: the runner writes
# checkpoints.json into the output dir, so re-launching with the same RUN_ID
# skips completed units.
#
# Knobs (env): EFESTOAI_RUN_ID, BASE_URL (default https://127.0.0.1:8000),
#   SUITES (default throughput,speedbench,longctx),
#   CONCURRENCY (default 1,2,4,8), REPLICATES (default 1),
#   NUM_REQUESTS (default 50), IN/OUT tokens (default 2048/128),
#   EXTRA_ARGS (appended verbatim to the runner command).
# Usage: ./scripts/run-benchmark.sh [--key-file F] [runner args...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNNER="$ROOT/benchmarks/runner/h100_bench.py"
[ -f "$RUNNER" ] || { printf 'ERROR: %s not found\n' "$RUNNER" >&2; exit 1; }

RUN_ID="${EFESTOAI_RUN_ID:-$(date +%Y%m%d-%H%M%S)}"
BASE_URL="${BASE_URL:-https://127.0.0.1:${PORT:-8000}}"
SUITES="${SUITES:-throughput,speedbench,longctx}"
CONCURRENCY="${CONCURRENCY:-1,2,4,8}"
REPLICATES="${REPLICATES:-1}"
NUM_REQUESTS="${NUM_REQUESTS:-50}"
IN_TOKENS="${IN_TOKENS:-2048}"
OUT_TOKENS="${OUT_TOKENS:-128}"
KEY_FILE=""
_extra=()
while [ $# -gt 0 ]; do
    case "$1" in
        --key-file) KEY_FILE="$2"; shift ;;
        *) _extra+=("$1") ;;
    esac
    shift
done

OUT="$ROOT/benchmarks/results/$RUN_ID"
LOG="$OUT/bench.log"
PIDF="$OUT/bench.pid"
mkdir -p "$OUT"

# Refuse a second campaign on the same run-id while one is alive.
if [ -f "$PIDF" ]; then
    old="$(cat "$PIDF" 2>/dev/null || true)"
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
        printf 'ERROR: benchmark %s already running (pid %s) — use benchmark-status.sh or a new RUN_ID\n' "$RUN_ID" "$old" >&2
        exit 1
    fi
fi

cmd=(python3 -I "$RUNNER"
     --base-url "$BASE_URL" --insecure
     --model "${MODEL:-qwen4}"
     --runtime perence
     --suites "$SUITES"
     --concurrency "$CONCURRENCY"
     --replicates "$REPLICATES"
     --num-requests "$NUM_REQUESTS"
     --input-tokens "$IN_TOKENS"
     --output-tokens "$OUT_TOKENS"
     --output-dir "$OUT")
if [ -n "$KEY_FILE" ]; then cmd+=(--key-file "$KEY_FILE"); fi
if [ -n "${EXTRA_ARGS:-}" ]; then
    read -r -a _ea <<< "$EXTRA_ARGS"
    cmd+=("${_ea[@]}")
fi
cmd+=("${_extra[@]}")

printf '==> benchmark %s\n' "$RUN_ID"
printf '    base=%s suites=%s concurrency=%s replicates=%s\n' "$BASE_URL" "$SUITES" "$CONCURRENCY" "$REPLICATES"
printf '    output=%s\n' "$OUT"
printf '    log: %s\n' "$LOG"

nohup "${cmd[@]}" > "$LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PIDF"
printf '    pid=%s (detached)\n' "$pid"
printf '==> status: ./scripts/benchmark-status.sh %s   (or: make benchmark-status RUN_ID=%s)\n' "$OUT" "$RUN_ID"
