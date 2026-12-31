#!/usr/bin/env bash
# benchmark-status.sh — status of a running or finished benchmark campaign
# (make benchmark-status [RUN_ID]). Shows: process state, live log tail, and
# the per-suite summary table when summary.json exists.
#
# Usage: ./scripts/benchmark-status.sh [RUN_ID|results-dir]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RESULTS="$ROOT/benchmarks/results"

arg="${1:-}"
if [ -n "$arg" ]; then
    case "$arg" in
        /*|"$RESULTS"/*) OUT="$arg" ;;
        *) OUT="$RESULTS/$arg" ;;
    esac
else
    # Latest run dir (by mtime).
    OUT="$(ls -1dt "$RESULTS"/*/ 2>/dev/null | head -1)"
    OUT="${OUT%/}"
fi
[ -n "$OUT" ] && [ -d "$OUT" ] || { printf 'ERROR: no benchmark results found (looked in %s)\n' "$RESULTS" >&2; exit 1; }

printf '=== benchmark status: %s ===\n' "${OUT#$ROOT/}"

PIDF="$OUT/bench.pid"
LOG="$OUT/bench.log"
STATE="finished/idle"
if [ -f "$PIDF" ]; then
    pid="$(cat "$PIDF" 2>/dev/null || true)"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        STATE="RUNNING (pid $pid)"
    else
        STATE="stopped (stale pid $pid)"
    fi
fi
printf 'state:  %s\n' "$STATE"

if [ -f "$LOG" ]; then
    echo "--- log tail ---"
    tail -n 12 "$LOG"
    echo
fi

SUM="$OUT/summary.json"
if [ -f "$SUM" ] && command -v jq >/dev/null 2>&1; then
    echo "--- summary: medians by unit (suite/subset/concurrency) ---"
    jq -r '.medians_by_unit | to_entries[] |
      .key as $k | .value as $v |
      [$k,
       ($v.output_tok_s_median   | tostring),
       ($v.ttft_s_p50_median     | tostring),
       ($v.tpot_s_p50_median     | tostring),
       ($v.n_replicates          | tostring),
       ($v.n_error_total         | tostring)
      ] | @tsv' "$SUM" 2>/dev/null \
        | { printf '%-38s %12s %12s %12s %5s %5s\n' \
              "unit" "tok/s(med)" "ttft_s_p50" "tpot_s_p50" "reps" "err"; \
            while IFS=$'\t' read -r k tps ttft tpot reps err; do
                printf '%-38s %12s %12s %12s %5s %5s\n' "$k" "$tps" "$ttft" "$tpot" "$reps" "$err"
            done; }
    echo
    jq -r '"  run: \(.run_id)  finished: \(.finished_utc)  units: \(.n_units_measured)  errors: \(.n_request_errors)"' "$SUM" 2>/dev/null || true
elif [ -f "$SUM" ]; then
    echo "--- summary.json present (install jq for the table) ---"
    head -c 600 "$SUM"; echo
fi

CKPT="$OUT/checkpoints.json"
if [ -f "$CKPT" ] && command -v jq >/dev/null 2>&1; then
    n="$(jq 'length' "$CKPT" 2>/dev/null || echo '?')"
    printf 'checkpoints: %s completed units (resume-aware)\n' "$n"
fi
[ "$STATE" = "finished/idle" ] || true
