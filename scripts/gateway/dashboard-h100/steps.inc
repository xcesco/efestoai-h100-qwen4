    # EfestoAI timing feed. One sample per scheduler step, not per request.
    if [[ $line == '{'*'"emitted":'* && $line == *'"elapsed_us":'* ]]; then
      if (( steps_count % 4096 == 0 )) && [[ -f /events/steps ]] && [[ $(stat -c %s /events/steps) -gt 8388608 ]]; then
        mv -f /events/steps /events/steps.old || :
      fi
      printf '%s %s\n' "$EPOCHREALTIME" "$line" >>/events/steps || :
      ((++steps_count))
    fi
