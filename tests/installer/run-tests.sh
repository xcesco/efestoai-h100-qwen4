#!/usr/bin/env bash
# run-tests.sh — automated tests for install.sh (make test-installer).
#
# Sources install.sh (functions only — the BASH_SOURCE guard keeps main()
# out) and exercises the pure logic with NO GPU, NO docker, NO network:
#   1. m_get / m_rel_field / m_files — jq path == python3 fallback path
#   2. state_set/state_get roundtrip + load via state_file
#   3. dur_secs unit conversion
#   4. acquire_lock — create, same-holder detection, stale takeover
#   5. parse_args — option capture + unknown-option rejection
#   6. full --dry-run on a temp dir (EFESTOAI_PREFLIGHT_GPU=warn): plan ok
#   7. port_conflict — own-container skip vs real listener conflict
#   8. stdin execution — one-command installer entry point (curl | bash)
#
# Usage: ./tests/installer/run-tests.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
D="$(mktemp -d /tmp/efestoai-installer-tests.XXXXXX)"
trap 'rm -rf "$D"' EXIT

PASS=0; FAIL=0; FAILS=()
ok()  { PASS=$((PASS + 1)); printf '[OK]   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); FAILS+=("$1${2:+ — $2}"); printf '[FAIL] %s%s\n' "$1" "${2:+ — $2}" >&2; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected '$2', got '$3'"; fi; }

# ---------------------------------------------------------------------------
# Source install.sh (functions only). install.sh sets -e; the suite manages
# rc manually, so relax it again here.
# shellcheck source=../../install.sh
. "$ROOT/install.sh"
set +e
MANIFEST_FILE="$ROOT/install-manifest.json"
CFG_RELEASE="$(jq -r '.stable' "$MANIFEST_FILE" 2>/dev/null \
             || python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["stable"])' "$MANIFEST_FILE")"
[ -n "$CFG_RELEASE" ] || { echo "FATAL: cannot read stable release"; exit 1; }

# A PATH with python3 but WITHOUT jq (forces the fallback paths).
NOJQ="$D/nojq-bin"
mkdir -p "$NOJQ"
ln -sf "$(command -v python3)" "$NOJQ/python3"
[ -x "$NOJQ/python3" ] || { echo "FATAL: python3 not found"; exit 1; }

echo "=== installer tests (release $CFG_RELEASE) ==="

# --- 1. manifest access: jq path == python fallback ---------------------------
# (m_get contract: <jq-expr> <key>... — the fallback walks the keys.)
JQ_STABLE="$(m_get .stable stable)"
PY_STABLE="$( PATH="$NOJQ" m_get .stable stable )"
eq "m_get .stable: jq == python fallback" "$JQ_STABLE" "$PY_STABLE"
[ -n "$JQ_STABLE" ] && ok "m_get .stable: non-empty ($JQ_STABLE)" || bad "m_get .stable empty"

JQ_REL="$(m_rel_field stable)"
PY_REL="$( PATH="$NOJQ" m_rel_field stable )"
eq "m_rel_field: jq == python fallback" "$JQ_REL" "$PY_REL"

JQ_FILES="$(m_files | sort)"
PY_FILES="$( PATH="$NOJQ" m_files | sort )"
eq "m_files: jq == python fallback" "$JQ_FILES" "$PY_FILES"
nfiles="$(printf '%s\n' "$JQ_FILES" | grep -c . || true)"
if [ "$nfiles" -ge 3 ]; then ok "m_files: lists $nfiles release files"
else bad "m_files: too few files ($nfiles)"; fi

JQ_NAME="$(m_model_name)"
PY_NAME="$( PATH="$NOJQ" m_model_name )"
eq "m_model_name: jq == python fallback" "$JQ_NAME" "$PY_NAME"
eq "m_model_name: single release model" "Qwen4-35B-A3B-H8-FP8-DFlash2" "$JQ_NAME"

# --- 2. state roundtrip ---------------------------------------------------------
CFG_DIR="$D/state-dir"
mkdir -p "$CFG_DIR"
SF="$(state_file "$CFG_DIR")"
state_set "$SF" release "9.9.9"
state_set "$SF" port "9999"
state_set "$SF" release "10.0.0"          # upsert, not append
eq "state_get: upsert keeps last value" "10.0.0" "$(state_get release)"
eq "state_get: second key" "9999" "$(state_get port)"
eq "state_get: missing key is empty+rc0" "" "$(state_get nope)"
eq "state_get: rc 0 on missing file" "0" \
   "$( CFG_DIR="$D/absent"; state_file "$CFG_DIR" >/dev/null; state_get x; echo $? )"

# --- 3. dur_secs -----------------------------------------------------------------
eq "dur_secs 60s"  "60"   "$(dur_secs 60s)"
eq "dur_secs 90s"  "90"   "$(dur_secs 90s)"
eq "dur_secs 15m"  "900"  "$(dur_secs 15m)"
eq "dur_secs 1h"   "3600" "$(dur_secs 1h)"
eq "dur_secs 900s" "900"  "$(dur_secs 900s)"

# --- 4. acquire_lock ---------------------------------------------------------------
CFG_DIR="$D/lock-dir"
acquire_lock
eq "lock: dir created" "yes" \
   "$([ -d "$LOCK_DIR" ] && echo yes)"
eq "lock: pid file == this shell" "$$" "$(cat "$LOCK_DIR/pid")"
# Stale takeover: holder pid dead -> next acquire succeeds and rewrites pid.
printf '999999999\n' > "$LOCK_DIR/pid"
acquire_lock
eq "lock: stale takeover rewrites pid" "$$" "$(cat "$LOCK_DIR/pid")"
rm -f "$LOCK_DIR/pid"; rmdir "$LOCK_DIR"

# --- 5. parse_args --------------------------------------------------------------------
out="$(
    parse_args --dir /opt/x --port 9123 --slots 2 --capacity 262144 \
               --kv-dtype fp8 --alias mymodel --container-name c1 \
               --project-name p1 --bind 127.0.0.1 --dry-run -y
    printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s' \
        "$DIR_OPT" "$PORT_OPT" "$SLOTS_OPT" "$CAPACITY_OPT" "$KV_OPT" \
        "$ALIAS_OPT" "$CONTAINER_OPT" "$PROJECT_OPT" "$BIND_OPT" \
        "$DRY_RUN$NONINTERACTIVE"
)"
eq "parse_args: captures all options" \
   "/opt/x|9123|2|262144|fp8|mymodel|c1|p1|127.0.0.1|11" "$out"
# Reset globals for the next test.
MODE="install"; DRY_RUN=0; NONINTERACTIVE=0
DIR_OPT=""; PORT_OPT=""; SLOTS_OPT=""; CAPACITY_OPT=""; KV_OPT=""
ALIAS_OPT=""; CONTAINER_OPT=""; PROJECT_OPT=""; BIND_OPT=""

rc_unknown="$(
    ( parse_args --bogus ) >/dev/null 2>&1; echo $?
)"
eq "parse_args: unknown option rejected (rc 1)" "1" "$rc_unknown"
rc_needvalue="$(
    ( parse_args --port ) >/dev/null 2>&1; echo $?
)"
eq "parse_args: missing value rejected (rc 2)" "2" "$rc_needvalue"

# --- 6. full dry-run (no GPU/docker/network) ------------------------------------------
out="$D/dryrun.log"
EFESTOAI_PREFLIGHT_GPU=warn \
    "$ROOT/install.sh" --dry-run -y --source-dir "$ROOT" \
    --dir "$D/inst" --port 8123 > "$out" 2>&1
rc=$?
eq "dry-run: rc 0" "0" "$rc"
grep -q "dry-run plan" "$out"        && ok "dry-run: plan printed"        || bad "dry-run: no plan"
grep -q "models: plan ok" "$out"      && ok "dry-run: models plan ok"      || bad "dry-run: models plan"
grep -q "qwen.h8" "$out"              && ok "dry-run: checkpoint planned"  || bad "dry-run: no qwen.h8"
grep -q "tokenizer/tiktoken.model" "$out" && ok "dry-run: tokenizer planned" || bad "dry-run: no tokenizer"
grep -qE "token:" "$out"              && ok "dry-run: token plan printed"  || bad "dry-run: no token plan"
grep -q "PRCH8F01\|magic" "$out" || true   # magic only verified on real download

# --- stdin execution (the documented curl | bash entry point) ------------------
# Feed the real installer over stdin without network or GPU side effects.
out="$D/stdin-help.log"
cat "$ROOT/install.sh" | bash -s -- --help > "$out" 2>&1
rc=$?
eq "stdin --help: rc 0" "0" "$rc"
grep -q -- "--source-dir" "$out" && ok "stdin --help: usage printed" || bad "stdin --help: no usage"
out="$D/stdin-dryrun.log"
cat "$ROOT/install.sh" | EFESTOAI_PREFLIGHT_GPU=warn bash -s -- \
    --dry-run -y --source-dir "$ROOT" --dir "$D/inst-stdin" --port 8124 > "$out" 2>&1
rc=$?
eq "stdin dry-run: rc 0" "0" "$rc"
grep -q "dry-run plan" "$out" && ok "stdin dry-run: main ran" || bad "stdin dry-run: no plan"
grep -q "models: plan ok" "$out" && ok "stdin dry-run: model plan printed" || bad "stdin dry-run: no model plan"

# --- 7. port_conflict: own-container skip vs real conflict ------------------------
# Regression: `docker port` prints "8000/tcp -> 0.0.0.0:PORT" — the old
# guard matched ":PORT->" (never) and the update path died claiming the
# install's OWN container occupied the port.
FAKEBIN="$D/fakebin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/docker" <<'EOF'
#!/usr/bin/env bash
# fake docker: `port <container>` prints the publish line of $FAKE_PUB.
[ "$1" = "port" ] && { printf '8000/tcp -> 0.0.0.0:%s\n' "$FAKE_PUB"; exit 0; }
exit 0
EOF
chmod +x "$FAKEBIN/docker"
CFG_CONTAINER="efestoai-qwen4"
# Listener on 8391 so the /dev/tcp probe succeeds for that port.
python3 -I -m http.server 8391 --bind 127.0.0.1 >/dev/null 2>&1 &
LPID=$!
sleep 1
rc="$( PATH="$FAKEBIN:$PATH" FAKE_PUB=8391 port_conflict 8391; echo $? )"
eq "port_conflict: own container publishes the port -> free" "1" "$rc"
rc="$( PATH="$FAKEBIN:$PATH" FAKE_PUB=8393 port_conflict 8391; echo $? )"
eq "port_conflict: foreign listener on the port -> conflict" "0" "$rc"
rc="$( PATH="$FAKEBIN:$PATH" FAKE_PUB=8393 port_conflict 8395; echo $? )"
eq "port_conflict: nothing on the port -> free" "1" "$rc"
kill "$LPID" 2>/dev/null; wait "$LPID" 2>/dev/null

echo
printf '=== installer tests: %d ok, %d fail ===\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then printf '  - %s\n' "${FAILS[@]}"; fi
[ "$FAIL" -eq 0 ]
