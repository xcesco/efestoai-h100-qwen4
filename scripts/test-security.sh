#!/usr/bin/env bash
# test-security.sh — security validation (make test-security).
#
# Auth matrix (401/200), secret hygiene (0600 key, never in env/inspect/logs),
# container hardening (read_only rootfs, no-new-privileges, cap_drop ALL,
# secrets mounted ro) — the docker checks run only when the container exists.
#
# Usage: ./scripts/test-security.sh [--base-url URL] [--port N] [--key-file F]
#        [--container NAME]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=lib/test-common.sh
. "$ROOT/scripts/lib/test-common.sh"

CONTAINER_OPT=""
_args=()
while [ $# -gt 0 ]; do
    case "$1" in
        --container) CONTAINER_OPT="$2"; shift ;;
        *) _args+=("$1") ;;
    esac
    shift
done
tc_init "${_args[@]}"
CONTAINER="${CONTAINER_OPT:-${EFESTOAI_CONTAINER_NAME:-efestoai-qwen4}}"

echo ">>> test-security against $TC_BASE (container: $CONTAINER)"

# 1. Auth matrix.
tc_request GET /v1/models "" 30 none
tc_eq "no auth: 401" 401 "$TC_HTTP"
tc_request GET /v1/models "" 30 wrong
tc_eq "wrong key: 401" 401 "$TC_HTTP"
tc_request GET /v1/models "" 30 auth
tc_eq "correct key: 200" 200 "$TC_HTTP"

# 2. /health stays unauthenticated (probe/liveness must not need the key).
tc_request GET /health "" 30 none
tc_eq "health: 200 without auth" 200 "$TC_HTTP"

# 3. Secret hygiene: key file 0600 + 64 hex chars (openssl rand -hex 32).
if [ -n "$TC_KEY" ]; then
    key_len="${#TC_KEY}"
    tc_eq "api key: 64 hex chars (256-bit)" 64 "$key_len"
    if [[ "$TC_KEY" =~ ^[0-9a-f]+$ ]]; then
        tc_ok "api key: lowercase hex"
    else
        tc_bad "api key: lowercase hex" "got non-hex"
    fi
fi
for f in "$ROOT/secrets/api-key"; do
    if [ -f "$f" ]; then
        perms="$(stat -c '%a' "$f")"
        tc_eq "key file 0600: $f" 600 "$perms"
    fi
done

# 4. Container hardening (skip gracefully when the container is absent —
#    e.g. tests run against the unified stack or a remote gateway).
if docker inspect "$CONTAINER" >/dev/null 2>&1; then
    ro="$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$CONTAINER")"
    tc_eq "container: read_only rootfs" true "$ro"
    nnp="$(docker inspect -f '{{range .HostConfig.SecurityOpt}}{{.}}{{"\n"}}{{end}}' "$CONTAINER" | grep -c 'no-new-privileges' || true)"
    tc_gt "container: no-new-privileges set" 1 "$nnp"
    # tc_has/tc_lacks take FILE arguments (contract in test-common.sh).
    docker inspect -f '{{json .HostConfig.CapDrop}}' "$CONTAINER" > "$TC_TMPDIR/capdrop.txt"
    tc_has "container: cap_drop ALL" "ALL" "$TC_TMPDIR/capdrop.txt"
    # Secrets mounted read-only. (Newer docker exposes Mounts[].Mode;
    # the old .RO key is gone on compose v5 hosts.)
    docker inspect -f '{{range .Mounts}}{{.Destination}}:{{.Mode}} {{end}}' "$CONTAINER" \
        > "$TC_TMPDIR/mounts.txt"
    tc_has "container: /run/secrets mounted ro" "/run/secrets:ro" "$TC_TMPDIR/mounts.txt"
    # Key never leaks into inspect (env/cmd) nor recent logs.
    insp="$(docker inspect "$CONTAINER")"
    tc_lacks "container: api key absent from docker inspect" "$TC_KEY" <(printf '%s' "$insp")
    logs="$(docker logs --tail 400 "$CONTAINER" 2>&1 || true)"
    tc_lacks "container: api key absent from logs (tail 400)" "$TC_KEY" <(printf '%s' "$logs")
    # Restart policy + healthcheck wired.
    pol="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$CONTAINER")"
    tc_ne "container: restart policy set" "" "$pol"
    hc="$(docker inspect -f '{{len .State.Health}}' "$CONTAINER" 2>/dev/null || echo 0)"
    tc_gt "container: healthcheck configured" 1 "$hc"
else
    echo "[SKIP] docker checks — container '$CONTAINER' not on this host"
fi

tc_summary "test-security"
