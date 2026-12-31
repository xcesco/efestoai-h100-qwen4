#!/usr/bin/env bash
# ci-static.sh — static CI without GPU/service (make test-ci):
#   1. bash -n on every shell script in the repo
#   2. shellcheck (when installed) on every shell script
#   3. python3 -m py_compile on every python file + pytest tests/bench
#      (bench-client suite against a mock SSE server — no GPU)
#   4. jq validation of the JSON artifacts (manifests, workload checksums)
#   5. scripts/verify-pins.sh (pin coherence; needs the submodule)
#   6. tests/github-workflow/run-tests.sh (mock-gh protocol tests)
# Exit 0 when everything passes.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PASS=0; FAIL=0
ok()  { printf '[OK]   %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '[FAIL] %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

sh_files="$(git ls-files '*.sh' 2>/dev/null || find . -name '*.sh' -not -path './.git/*' -not -path './upstream/*')"
py_files="$(git ls-files '*.py' 2>/dev/null || find . -name '*.py' -not -path './.git/*' -not -path './upstream/*')"

# 1/2. shell syntax (+ shellcheck when available).
sh_nfail=0; sc_fail=0; sc_n=0
have_sc=0; command -v shellcheck >/dev/null 2>&1 && have_sc=1
while IFS= read -r f; do
    [ -n "$f" ] || continue
    bash -n "$f" 2>/dev/null || { bad "bash -n: $f"; sh_nfail=$((sh_nfail + 1)); }
    if [ "$have_sc" = 1 ]; then
        sc_n=$((sc_n + 1))
        shellcheck -S warning "$f" >/dev/null 2>&1 || { bad "shellcheck: $f"; sc_fail=$((sc_fail + 1)); }
    fi
done <<< "$sh_files"
[ "$sh_nfail" = 0 ] && ok "bash -n: all shell scripts ($(wc -l <<< "$sh_files") files)"
if [ "$have_sc" = 1 ]; then
    [ "$sc_fail" = 0 ] && ok "shellcheck (-S warning): all shell scripts ($sc_n files)" \
    else bad "shellcheck: $sc_fail/$sc_n scripts with warnings"
else
    printf '[SKIP] shellcheck not installed (apt install shellcheck)\n'
fi

# 3. python compile + bench-client tests (mock SSE server, no GPU).
py_fail=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    python3 -I -m py_compile "$f" 2>/dev/null || { bad "py_compile: $f"; py_fail=$((py_fail + 1)); }
done <<< "$py_files"
[ "$py_fail" = 0 ] && ok "py_compile: all python files ($(wc -l <<< "$py_files") files)"
if python3 -m pytest --version >/dev/null 2>&1; then
    if python3 -m pytest tests/bench -q >/tmp/efestoai-ci-pytest.log 2>&1; then
        ok "bench client tests (pytest tests/bench): $(tail -1 /tmp/efestoai-ci-pytest.log)"
    else
        bad "bench client tests (see /tmp/efestoai-ci-pytest.log)"
        tail -5 /tmp/efestoai-ci-pytest.log >&2
    fi
else
    printf '[SKIP] pytest not installed (python3 -m pip install --user pytest)\n'
fi

# 4. JSON artifacts.
json_fail=0
for j in install-manifest.json huggingface/manifest.json \
         benchmarks/workloads/speedbench/FREEZE-MANIFEST.json; do
    [ -f "$j" ] || continue
    if command -v jq >/dev/null 2>&1; then
        jq . "$j" >/dev/null 2>&1 || { bad "valid JSON: $j"; json_fail=$((json_fail + 1)); }
    else
        python3 -I -c "import json; json.load(open(sys.argv[1]))" "$j" 2>/dev/null \
            || { bad "valid JSON (python): $j"; json_fail=$((json_fail + 1)); }
    fi
done
[ "$json_fail" = 0 ] && ok "JSON artifacts parse"

# 5. pins (pre-push tolerance: the image digest placeholder is expected
#    until the Docker Hub push; the strict gate is `make verify-pins`).
if ./scripts/verify-pins.sh --allow-pending >/tmp/efestoai-ci-pins.log 2>&1; then
    ok "verify-pins"
else
    bad "verify-pins (see /tmp/efestoai-ci-pins.log)"
    tail -5 /tmp/efestoai-ci-pins.log >&2
fi

# 6. github-workflow protocol tests.
if ./tests/github-workflow/run-tests.sh >/tmp/efestoai-ci-ghw.log 2>&1; then
    ok "github-workflow tests"
else
    bad "github-workflow tests (see /tmp/efestoai-ci-ghw.log)"
    tail -5 /tmp/efestoai-ci-ghw.log >&2
fi

echo
printf '=== ci-static: %d ok, %d fail ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
