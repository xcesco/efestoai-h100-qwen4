#!/usr/bin/env bash
# test-agentic.sh — agentic multi-turn tool-calling validation
# (make test-agentic).
#
# Turn 1: tools + tool_choice=auto -> the engine must emit a tool_calls
#         message (finish_reason=tool_calls) with a well-formed arguments
#         JSON object.
# Turn 2: replay assistant(tool_calls) + tool(result) -> the model must
#         produce a final natural-language answer using the tool output.
# Turn 3: tool_choice=none -> no tool call, plain answer.
#
# Usage: ./scripts/test-agentic.sh [--base-url URL] [--port N] [--key-file F]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/test-common.sh
. "$ROOT/scripts/lib/test-common.sh"
tc_init "$@"

echo ">>> test-agentic against $TC_BASE"

TOOLS='[{"type":"function","function":{"name":"get_weather","description":"Current weather for a city","parameters":{"type":"object","properties":{"city":{"type":"string","description":"City name"}},"required":["city"]}}}]'
Q1='What is the weather in London right now? Use the get_weather tool.'
A1_TOOL='get_weather'
A1_ARGS='{"city": "London"}'

# --- Turn 1: expect a tool call -------------------------------------------------
tc_payload "$TC_TMPDIR/t1.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': '$Q1'}],
  'tools': $TOOLS,
  'tool_choice': 'auto',
  'max_tokens': 256, 'temperature': 0, 'stream': False,
}"
tc_request POST /v1/chat/completions "$TC_TMPDIR/t1.json" 300 auth
tc_eq "turn1: 200" 200 "$TC_HTTP"
fr="$(tc_jget "$TC_BODY" "d['choices'][0].get('finish_reason') or ''")"
tc_eq "turn1: finish_reason=tool_calls" "tool_calls" "$fr"
tname="$(tc_jget "$TC_BODY" "d['choices'][0]['message']['tool_calls'][0]['function']['name']")"
tc_eq "turn1: tool name get_weather" "$A1_TOOL" "$tname"
targs="$(tc_jget "$TC_BODY" "d['choices'][0]['message']['tool_calls'][0]['function']['arguments']")"
city="$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1]).get("city",""))' "$targs")"
tc_eq "turn1: arguments JSON carries city=London" "London" "$city"

# --- Turn 2: feed the tool result, expect a final answer -------------------------
tc_payload "$TC_TMPDIR/t2.json" "{
  'model': '$TC_MODEL',
  'messages': [
    {'role': 'user', 'content': '$Q1'},
    {'role': 'assistant', 'content': None, 'tool_calls': [
      {'id': 'call_1', 'type': 'function',
       'function': {'name': '$A1_TOOL', 'arguments': '$(printf '%s' "$targs" | sed "s/\x27/\\\\\x27/g")'}}
    ]},
    {'role': 'tool', 'tool_call_id': 'call_1',
     'content': '{\"city\": \"London\", \"temp_c\": 9, \"condition\": \"light rain\", \"wind_kph\": 24}'},
  ],
  'max_tokens': 256, 'temperature': 0, 'stream': False,
}"
tc_request POST /v1/chat/completions "$TC_TMPDIR/t2.json" 300 auth
tc_eq "turn2: 200" 200 "$TC_HTTP"
fr2="$(tc_jget "$TC_BODY" "d['choices'][0].get('finish_reason') or ''")"
tc_ne "turn2: finishes (not another tool call)" "tool_calls" "$fr2"
ans="$(tc_jget "$TC_BODY" "d['choices'][0]['message'].get('content') or ''")"
tc_ne "turn2: non-empty final answer" "" "$ans"
if printf '%s' "$ans" | grep -qiE 'rain|9|londra|london|wet|umbrell'; then
    tc_ok "turn2: answer uses the tool result"
else
    tc_bad "turn2: answer uses the tool result" "answer='$ans'"
fi

# --- Turn 3: tool_choice=none forces a plain answer -------------------------------
tc_payload "$TC_TMPDIR/t3.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': '$Q1'}],
  'tools': $TOOLS,
  'tool_choice': 'none',
  'max_tokens': 256, 'temperature': 0, 'stream': False,
}"
tc_request POST /v1/chat/completions "$TC_TMPDIR/t3.json" 300 auth
tc_eq "turn3: 200" 200 "$TC_HTTP"
has_tc="$(tc_jget "$TC_BODY" "'tool_calls' in (d['choices'][0]['message'] or {})")"
tc_eq "turn3: no tool_calls with tool_choice=none" "False" "$has_tc"

tc_summary "test-agentic"
