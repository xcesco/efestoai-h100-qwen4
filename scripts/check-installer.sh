#!/usr/bin/env bash
# check-installer.sh — installer/manifest/compose coherence (no GPU, no
# service): bash -n on install.sh, manifest JSON validity, the two checksum
# pins, and the deploy-compose `config -q` gate with a complete .env.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PASS=0; FAIL=0
ok()   { printf '[OK]   %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '[FAIL] %s\n' "$1" >&2; FAIL=$((FAIL+1)); }

bash -n install.sh && ok "install.sh: bash -n" || bad "install.sh: syntax error"
bash -n scripts/container-entrypoint.sh && ok "container-entrypoint.sh: bash -n" || bad "container-entrypoint.sh: syntax error"

if command -v jq >/dev/null 2>&1; then
    jq . install-manifest.json >/dev/null 2>&1 && ok "install-manifest.json: valid JSON" || bad "install-manifest.json: invalid JSON"
else
    python3 -I -c "import json; json.load(open('install-manifest.json'))" 2>/dev/null \
        && ok "install-manifest.json: valid JSON (python)" || bad "install-manifest.json: invalid JSON"
fi

# Checksum pins (same checks as verify-pins.sh — kept independent so this
# script stays usable without the submodule).
sha_of() { sha256sum "$1" | awk '{print $1}'; }
trim()   { printf '%s' "$1" | tr -d ' \t,'; }
man_sum="$(sha_of install-manifest.json)"
pinned_man="$(trim "$(sed -n 's/^MANIFEST_SHA256="\([^"]*\)"/\1/p' install.sh | head -1)")"
[ "$pinned_man" = "$man_sum" ] && ok "MANIFEST_SHA256 pin" || bad "MANIFEST_SHA256 pin ($pinned_man != $man_sum)"
compose_sum="$(sha_of deploy/docker-compose.yml)"
pinned_compose="$(trim "$(sed -n 's/"compose_sha256": "\([^"]*\)"/\1/p' install-manifest.json | head -1)")"
[ "$pinned_compose" = "$compose_sum" ] && ok "compose_sha256 pin" || bad "compose_sha256 pin ($pinned_compose != $compose_sum)"

legacy_sum="$(sha_of deploy/docker-compose.legacy.yml)"
pinned_legacy="$(trim "$(sed -n 's/"legacy_compose_sha256": "\([^"]*\)"/\1/p' install-manifest.json | head -1)")"
[ "$legacy_sum" = "$pinned_legacy" ] && ok "legacy_compose_sha256 pin" || bad "legacy_compose_sha256 mismatch"

# Deploy-compose config gate with a complete generated-style .env.
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    tmp="$(mktemp -d)"
    cp deploy/docker-compose.yml "$tmp/"
    cat > "$tmp/.env" <<'EOF'
EFESTOAI_PROJECT_NAME=efestoai-qwen4
EFESTOAI_CONTAINER_NAME=efestoai-qwen4
EFESTOAI_IMAGE=xcesco/efestoai-h100-qwen4:1.0.1@sha256:0000000000000000000000000000000000000000000000000000000000000000
EFESTOAI_BIND=0.0.0.0
EFESTOAI_PORT=8000
EFESTOAI_PROTOCOL=http
EFESTOAI_MODELS_DIR=/tmp/efestoai-models
EFESTOAI_SECRETS_DIR=/tmp/efestoai-secrets
EFESTOAI_RESTART_POLICY=unless-stopped
EFESTOAI_UID=1000
EFESTOAI_GID=1000
EFESTOAI_MODEL_ALIAS=qwen4
EFESTOAI_NODE_ID=h100-nvl
EFESTOAI_HEALTH_INTERVAL=60s
EFESTOAI_HEALTH_TIMEOUT=10s
EFESTOAI_HEALTH_RETRIES=5
EFESTOAI_HEALTH_START_PERIOD=900s
TOKEN_FILE=/run/secrets/api-key
NVIDIA_VISIBLE_DEVICES=all
NVIDIA_DRIVER_CAPABILITIES=compute,utility
PERENCE_PORT=18000
PERENCE_SLOTS=4
PERENCE_CAPACITY=1048576
PERENCE_KV_DTYPE=fp8
PERENCE_DRAFT=
PERENCE_EXTRA_ARGS=
EOF
    (cd "$tmp" && docker compose -f docker-compose.yml config -q) \
        && ok "deploy compose: config -q with a complete .env" \
        || bad "deploy compose: config -q failed"
    cp deploy/docker-compose.legacy.yml "$tmp/docker-compose.yml"
    (cd "$tmp" && docker compose -f docker-compose.yml config -q) \
        && ok "legacy deploy compose: config -q" \
        || bad "legacy deploy compose: config -q failed"
    rm -rf "$tmp"
else
    printf '[SKIP] deploy compose config gate (no docker/compose)\n'
fi

# Repo compose config gate (defaults, no .env needed).
if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    (cd "$ROOT" && docker compose -f docker-compose.yml config -q) \
        && ok "repo compose: config -q (defaults)" \
        || bad "repo compose: config -q failed"
fi

echo
printf '=== check-installer: %d ok, %d fail ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]