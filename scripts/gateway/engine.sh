#!/bin/bash
set -eu
# Retain stderr in docker compose logs, pass only numeric usage records.
capture() {
  local line n=0 steps_count=0
  while IFS= read -r line; do
    printf '%s\n' "$line" >&2
    # EfestoAI timing feed. One sample per scheduler step, not per request.
    if [[ $line == '{'*'"emitted":'* && $line == *'"elapsed_us":'* ]]; then
      if (( steps_count % 4096 == 0 )) && [[ -f /events/steps ]] && [[ $(stat -c %s /events/steps) -gt 8388608 ]]; then
        mv -f /events/steps /events/steps.old || :
      fi
      printf '%s %s\n' "$EPOCHREALTIME" "$line" >>/events/steps || :
      ((++steps_count))
    fi
    if [[ $line == '{'*'"unix_ns":'* && $line == *'"usage":'* ]]; then
      if (( n % 512 == 0 )) && [[ -f /events/current ]] && [[ $(stat -c %s /events/current) -gt 8388608 ]]; then
        mv -f /events/current /events/previous
      fi
      printf '%s\n' "$line" >>/events/current
      ((++n))
    fi
  done
}
exec /opt/perence-h100 "$@" 2> >(capture)
