#!/usr/bin/env bash
# test-api.sh — API validation against the running gateway (make test-api).
#
# Covers the documented surface (README "API compatibility"):
#   /health (unauthenticated)          /v1/models (auth)
#   chat completions: non-streaming, streaming SSE + [DONE],
#   stream_options usage accounting, auth matrix (200/401),
#   documented engine gaps: /v1/messages, /v1/completions, /v1/responses -> 404.
#
# Usage: ./scripts/test-api.sh [--base-url URL] [--port N] [--key-file F] [--model NAME]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/test-common.sh
. "$ROOT/scripts/lib/test-common.sh"
tc_init "$@"

PROMPT='Reply with exactly: H100 ONLINE'
CHAT_TIMEOUT="${CHAT_TIMEOUT:-300}"

echo ">>> test-api against $TC_BASE (model: $TC_MODEL, key: ${TC_KEY:+set}${TC_KEY:-none})"

# 1. /health — unauthenticated passthrough.
tc_request GET /health "" 30 none
tc_eq "health: 200 without auth" 200 "$TC_HTTP"

# 2. /v1/models — authenticated.
tc_request GET /v1/models "" 30 auth
tc_eq "models: 200 with auth" 200 "$TC_HTTP"
tc_has "models: serves the '$TC_MODEL' alias" "$TC_MODEL" "$TC_BODY"

# 3. Auth matrix: no key / wrong key -> 401.
tc_request GET /v1/models "" 30 none
tc_eq "models: 401 without auth" 401 "$TC_HTTP"
tc_request GET /v1/models "" 30 wrong
tc_eq "models: 401 with wrong key" 401 "$TC_HTTP"

# 4. Chat completions, non-streaming: content + usage.
tc_payload "$TC_TMPDIR/chat.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': '$PROMPT'}],
  'max_tokens': 64, 'temperature': 0, 'stream': False,
  'stream_options': {'include_usage': True},
}"
tc_request POST /v1/chat/completions "$TC_TMPDIR/chat.json" "$CHAT_TIMEOUT" auth
tc_eq "chat: 200 (non-streaming)" 200 "$TC_HTTP"
content="$(tc_jget "$TC_BODY" "''.join(p.get('text','') for p in d['choices'][0]['message'].get('content',[]) if isinstance(p,dict)) if isinstance(d['choices'][0]['message'].get('content'),list) else (d['choices'][0]['message'].get('content') or '')" 2>/dev/null || true)"
tc_ne "chat: non-empty content" "" "$content"
ptok="$(tc_jget "$TC_BODY" "d.get('usage',{}).get('prompt_tokens')")"
ctok="$(tc_jget "$TC_BODY" "d.get('usage',{}).get('completion_tokens')")"
tc_gt "chat: usage.prompt_tokens reported" 1 "${ptok:-0}"
tc_gt "chat: usage.completion_tokens reported" 1 "${ctok:-0}"

# 5. Streaming SSE + final usage chunk + [DONE].
tc_payload "$TC_TMPDIR/chat-s.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': '$PROMPT'}],
  'max_tokens': 64, 'temperature': 0, 'stream': True,
  'stream_options': {'include_usage': True},
}"
tc_sse POST /v1/chat/completions "$TC_TMPDIR/chat-s.json" "$CHAT_TIMEOUT"
tc_eq "chat: 200 (streaming)" 200 "$TC_HTTP"
nchunks="$(grep -c '^data: ' "$TC_SSE" || true)"
tc_gt "chat stream: multiple SSE chunks" 3 "$nchunks"
tc_has "chat stream: terminates with [DONE]" "data: [DONE]" "$TC_SSE"
tc_has "chat stream: usage chunk (prompt_tokens)" "prompt_tokens" "$TC_SSE"
tc_has "chat stream: reasoning_content field present" "reasoning_content" "$TC_SSE" || \
    tc_ok "chat stream: (no reasoning in this response — thinking off)"

# 6. Documented engine gaps (verified live 2026-12-31): 404, not silent.
for gap in /v1/messages /v1/completions /v1/responses; do
    tc_request POST "$gap" "$TC_TMPDIR/chat.json" 30 auth
    tc_eq "$gap: 404 (documented gap)" 404 "$TC_HTTP"
done

# 7. Unknown route -> 404.
tc_request GET /v1/does-not-exist "" 30 auth
tc_eq "unknown route: 404" 404 "$TC_HTTP"

tc_summary "test-api"
