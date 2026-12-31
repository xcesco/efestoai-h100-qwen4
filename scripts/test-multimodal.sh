#!/usr/bin/env bash
# test-multimodal.sh — vision + thinking validation (make test-multimodal).
#
# Generates a solid-colour PNG in-place (python3 stdlib, no PIL) and checks
# the engine describes it through the OpenAI image_url content part; then
# checks reasoning_content streaming with enable_thinking=true.
#
# Usage: ./scripts/test-multimodal.sh [--base-url URL] [--port N] [--key-file F]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/test-common.sh
. "$ROOT/scripts/lib/test-common.sh"
tc_init "$@"

echo ">>> test-multimodal against $TC_BASE"

# 1. Generate an 8x8 solid red PNG -> data URL.
PNG_B64="$(python3 -I -c '
import base64, struct, zlib
w = h = 8
rgb = (220, 20, 60)   # crimson
raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
def chunk(tag, data):
    c = tag + data
    return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c))
png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw))
       + chunk(b"IEND", b""))
print(base64.b64encode(png).decode())
')"
[ -n "$PNG_B64" ] && tc_ok "png: generated 8x8 crimson PNG" || tc_bad "png: generation failed"
DATA_URL="data:image/png;base64,$PNG_B64"

# 2. Image input via the chat endpoint.
tc_payload "$TC_TMPDIR/vision.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': [
    {'type': 'text', 'text': 'What single colour fills this image? Answer with the colour name only.'},
    {'type': 'image_url', 'image_url': {'url': '$DATA_URL'}},
  ]}],
  'max_tokens': 48, 'temperature': 0, 'stream': False,
  'enable_thinking': False,
}"
tc_request POST /v1/chat/completions "$TC_TMPDIR/vision.json" 300 auth
tc_eq "vision: 200 with image_url part" 200 "$TC_HTTP"
answer="$(tc_jget "$TC_BODY" "d['choices'][0]['message'].get('content') or ''" 2>/dev/null || true)"
if printf '%s' "$answer" | grep -qiE 'crimson|red|rosso|scarlat'; then
    tc_ok "vision: describes the image colour ($answer)"
else
    tc_bad "vision: describes the image colour" "answer='$answer'"
fi

# 3. Thinking: enable_thinking -> reasoning_content in the SSE stream.
tc_payload "$TC_TMPDIR/think.json" "{
  'model': '$TC_MODEL',
  'messages': [{'role': 'user', 'content': 'A bat and a ball cost 110 in total. The bat costs 100 more than the ball. How much does the ball cost? Think step by step.'}],
  'max_tokens': 512, 'temperature': 0, 'stream': True,
  'enable_thinking': True,
  'stream_options': {'include_usage': True},
}"
tc_sse POST /v1/chat/completions "$TC_TMPDIR/think.json" 300
tc_eq "thinking: 200 (streaming)" 200 "$TC_HTTP"
if grep -q 'reasoning_content' "$TC_SSE"; then
    tc_ok "thinking: reasoning_content streamed"
else
    tc_bad "thinking: reasoning_content streamed" "not found in SSE"
fi
# The answer must still arrive (content deltas alongside reasoning).
if grep -q '"content"' "$TC_SSE"; then
    tc_ok "thinking: content deltas present"
else
    tc_bad "thinking: content deltas present" "not found in SSE"
fi

tc_summary "test-multimodal"
