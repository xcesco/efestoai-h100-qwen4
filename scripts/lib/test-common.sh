#!/usr/bin/env bash
# test-common.sh — shared HTTP assertions for the gateway test scripts
# (test-api / test-security / test-multimodal / test-agentic).
#
# Source it from a test script after `set -uo pipefail`, then call tc_init.
# Requires: curl + python3 (stdlib only). Talks to the GATEWAY (self-signed
# TLS -> curl -k for local test probes only; not a client trust check).
#
# tc_init [args]  parses:
#   --base-url URL   default protocol from EFESTOAI_PROTOCOL or https (legacy), port 8000
#   --port N         default 8000
#   --key-file F     API key file (default $ROOT/secrets/api-key if present)
#   --model NAME     served alias (default qwen4)
# Env fallbacks for the key: EFESTOAI_API_KEY, PICO_API_KEY, BENCH_API_KEY.
#
# After tc_init:
#   TC_BASE TC_MODEL TC_KEY TC_HTTP TC_BODY (temp file) TC_ERR (temp file)
#   tc_request METHOD PATH [BODY_FILE] [TIMEOUT] [AUTH]  — AUTH: auth|none|wrong|raw:<hdr>
#   tc_jget FILE PYEXPR   — eval a python expression over the JSON in FILE
#   tc_ok NAME / tc_bad NAME [MSG] / tc_summary — counters + exit code
#   TC_TMPDIR (removed by tc_summary)

TC_PASS=0; TC_FAIL=0; TC_FAILS=()

_tc_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

tc_init() {
    local port="${PORT:-8000}" base="" key_file="" model="qwen4"
    while [ $# -gt 0 ]; do
        case "$1" in
            --base-url) base="$2"; shift ;;
            --port) port="$2"; shift ;;
            --key-file) key_file="$2"; shift ;;
            --model) model="$2"; shift ;;
            -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}"; exit 0 ;;
            *) printf 'ERROR: tc_init: unknown option: %s\n' "$1" >&2; exit 2 ;;
        esac
        shift
    done
    TC_BASE="${base:-${EFESTOAI_PROTOCOL:-https}://127.0.0.1:$port}"
    TC_MODEL="$model"
    if [ -n "$key_file" ]; then
        TC_KEY="$(cat "$key_file")"
    elif [ -n "${EFESTOAI_API_KEY:-}" ]; then
        TC_KEY="$EFESTOAI_API_KEY"
    elif [ -n "${PICO_API_KEY:-}" ]; then
        TC_KEY="$PICO_API_KEY"
    elif [ -n "${BENCH_API_KEY:-}" ]; then
        TC_KEY="$BENCH_API_KEY"
    elif [ -f "$_tc_root/secrets/api-key" ]; then
        TC_KEY="$(cat "$_tc_root/secrets/api-key")"
    else
        TC_KEY=""
    fi
    TC_TMPDIR="$(mktemp -d /tmp/efestoai-tests.XXXXXX)"
    TC_BODY="$TC_TMPDIR/body.json"
    TC_ERR="$TC_TMPDIR/err.txt"
    TC_SSE="$TC_TMPDIR/sse.txt"
}

# tc_request METHOD PATH [BODY_FILE] [TIMEOUT] [AUTH]
#   AUTH=auth (default, Bearer TC_KEY) | none | wrong (Bearer wrong-key)
#   AUTH=raw:VALUE — literal extra header value
# Sets TC_HTTP (http code, 000 on transport error), TC_BODY, TC_ERR; rc=0
# always (assert on TC_HTTP).
tc_request() {
    local method="$1" path="$2" body="${3:-}" timeout="${4:-300}" auth="${5:-auth}"
    local -a hdr=(-H "Accept: application/json, text/event-stream")
    [ -n "$body" ] && hdr+=(-H "Content-Type: application/json")
    case "$auth" in
        auth)  [ -n "$TC_KEY" ] && hdr+=(-H "Authorization: Bearer $TC_KEY") ;;
        wrong) hdr+=(-H "Authorization: Bearer sk-wrong-key-0000") ;;
        none)  : ;;
        raw:*) hdr+=(-H "Authorization: ${auth#raw:}") ;;
    esac
    TC_HTTP="000"; : > "$TC_BODY"; : > "$TC_ERR"
    local -a cmd=(curl -sS -k --max-time "$timeout" -o "$TC_BODY" -w '%{http_code}'
                  -X "$method" "${hdr[@]}")
    if [ -n "$body" ]; then
        cmd+=(--data @"$body")
    fi
    TC_HTTP="$(("${cmd[@]}" "$TC_BASE$path" 2>"$TC_ERR") || true)"
    [ -n "$TC_HTTP" ] || TC_HTTP="000"
    return 0
}

# tc_sse METHOD PATH BODY_FILE TIMEOUT — streaming request, raw SSE kept in
# TC_SSE; TC_HTTP set as above.
tc_sse() {
    local method="$1" path="$2" body="$3" timeout="${4:-300}"
    local -a hdr=(-H "Content-Type: application/json"
                  -H "Accept: text/event-stream")
    [ -n "$TC_KEY" ] && hdr+=(-H "Authorization: Bearer $TC_KEY")
    TC_HTTP="000"; : > "$TC_SSE"; : > "$TC_ERR"
    TC_HTTP="$(curl -sS -k -N --max-time "$timeout" \
        -o "$TC_SSE" -w '%{http_code}' \
        -X "$method" "${hdr[@]}" --data @"$body" \
        "$TC_BASE$path" 2>"$TC_ERR" || true)"
    [ -n "$TC_HTTP" ] || TC_HTTP="000"
    return 0
}

# tc_jget FILE PYEXPR — evaluate PYEXPR with `d` bound to the parsed JSON.
tc_jget() {
    python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
print(eval(sys.argv[2]))' "$1" "$2"
}

# tc_payload FILE — build a JSON payload from a python expression too:
# tc_payload FILE PYDICT  (PYDICT evaluated with json/d in scope)
tc_payload() {
    python3 -I -c 'import json, sys
print(json.dumps(eval(sys.argv[1])))' "$2" > "$1"
}

tc_ok()  { TC_PASS=$((TC_PASS + 1)); printf '[OK]   %s\n' "$1"; }
tc_bad() { TC_FAIL=$((TC_FAIL + 1)); TC_FAILS+=("$1${2:+ — $2}"); printf '[FAIL] %s%s\n' "$1" "${2:+ — $2}" >&2; }

# tc_eq NAME EXPECTED ACTUAL
tc_eq() {
    if [ "$2" = "$3" ]; then tc_ok "$1"; else tc_bad "$1" "expected '$2', got '$3'"; fi
}
# tc_ne NAME UNWANTED ACTUAL
tc_ne() {
    if [ "$2" != "$3" ]; then tc_ok "$1"; else tc_bad "$1" "unexpected '$2'"; fi
}
# tc_has NAME NEEDLE FILE — grep -F
tc_has() {
    if grep -qF -- "$2" "$3"; then tc_ok "$1"; else tc_bad "$1" "missing '$2'"; fi
}
# tc_lacks NAME NEEDLE FILE
tc_lacks() {
    if grep -qF -- "$2" "$3"; then tc_bad "$1" "found '$2'"; else tc_ok "$1"; fi
}
# tc_gt NAME MIN VALUE — integer greater-than-or-equal
tc_gt() {
    if [ "${3:-0}" -ge "$2" ] 2>/dev/null; then tc_ok "$1"; else tc_bad "$1" "$3 < $2"; fi
}

tc_summary() {
    local label="${1:-tests}"
    printf '\n=== %s: %d ok, %d fail ===\n' "$label" "$TC_PASS" "$TC_FAIL"
    if [ "$TC_FAIL" -gt 0 ]; then
        printf '  - %s\n' "${TC_FAILS[@]}"
    fi
    rm -rf "$TC_TMPDIR" 2>/dev/null || true
    [ "$TC_FAIL" -eq 0 ]
}
