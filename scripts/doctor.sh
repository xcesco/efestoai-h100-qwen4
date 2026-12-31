#!/usr/bin/env bash
# Platform doctor: read-only inventory + prerequisite checks for
# efestoai-h100-qwen4 (H100-only distribution). No mutation, no service start.
set -uo pipefail

RED='\033[0;31m'; GRN='\033[0;32m'; YLW='\033[0;33m'; NC='\033[0m'
OK=0; WARN=0; FAIL=0

ok()   { printf "${GRN}[OK]${NC} %s\n" "$1"; OK=$((OK+1)); }
warn() { printf "${YLW}[WARN]${NC} %s\n" "$1"; WARN=$((WARN+1)); }
fail() { printf "${RED}[FAIL]${NC} %s\n" "$1"; FAIL=$((FAIL+1)); }
info() { printf "       %s\n" "$1"; }

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

echo "=== efestoai-h100-qwen4 — doctor ==="
echo
echo "--- Platform ---"
uname -a
grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"'
case "$(uname -m)" in
    x86_64) ok "arch x86_64 (linux/amd64 — the only supported platform)" ;;
    *) fail "arch $(uname -m) — H100-only distribution requires x86_64" ;;
esac
echo
echo "--- GPU (H100-only) ---"
if command -v nvidia-smi >/dev/null 2>&1; then
    gpu_line="$(nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader 2>/dev/null | head -1)"
    gpu_name="${gpu_line%%,*}"
    info "GPU: $gpu_line"
    case "$gpu_name" in
        *H100*) ok "GPU is an H100 ($gpu_name)" ;;
        "") warn "nvidia-smi returned no GPU name" ;;
        *) fail "GPU '$gpu_name' is not an H100 (NVL/SXM/PCIe)" ;;
    esac
    drv="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1)"
    info "driver: ${drv:-?}"
    case "${drv%%.*}" in
        ''|*[!0-9]*) warn "driver version unparseable" ;;
        *) if [ "${drv%%.*}" -ge 580 ]; then ok "driver R${drv%%.*} >= R580 (CUDA 13 compatible)"
           else fail "driver R${drv%%.*} < R580 (CUDA 13 compatible required)"; fi ;;
    esac
    vram="$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1)"
    if [ "${vram:-0}" -ge 79000 ] 2>/dev/null; then
        ok "VRAM ${vram} MiB (full preset reserves ~47 GiB)"
    else
        warn "VRAM ${vram:-?} MiB < 79000 MiB — reduced capacity may be needed"
    fi
else
    warn "nvidia-smi not found — GPU/driver not verified"
fi
echo
echo "--- Docker ---"
command -v docker >/dev/null 2>&1 && ok "docker: $(docker --version 2>/dev/null)" || fail "docker not found"
docker compose version >/dev/null 2>&1 && ok "compose: $(docker compose version 2>/dev/null | head -1)" || fail "docker compose v2 plugin not found"
if docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"'; then
    ok "nvidia container runtime registered"
else
    warn "nvidia runtime not in docker info (nvidia-ctk runtime configure --runtime=docker && restart docker)"
fi
info "docker root: $(docker info -f '{{.DockerRootDir}}' 2>/dev/null || echo '?') ($(df -h "$(docker info -f '{{.DockerRootDir}}' 2>/dev/null || echo /)" 2>/dev/null | awk 'NR==2{print $4" free"}'))"
echo
echo "--- Resources ---"
free -h | head -2
ram_gib="$(awk '/MemTotal/ {printf "%d", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)"
if [ "${ram_gib:-0}" -ge 48 ]; then ok "RAM ${ram_gib} GiB >= 48 GiB (PLE table is host-resident)"
else warn "RAM ${ram_gib} GiB < 48 GiB recommended"; fi
echo
echo "--- Install / service state ---"
if [ -f "$ROOT_DIR/.env" ]; then
    port="$(sed -n 's/^EFESTOAI_PORT=//p' "$ROOT_DIR/.env" | head -1)"; port="${port:-8000}"
    bind="$(sed -n 's/^EFESTOAI_BIND=//p' "$ROOT_DIR/.env" | head -1)"; bind="${bind:-<compose default 0.0.0.0>}"
    info ".env present: port=$port bind=$bind"
    if ss -tln 2>/dev/null | grep -q ":$port "; then info "port $port: BUSY (service running?)"
    else ok "port $port: free"; fi
    if [ -f "$ROOT_DIR/secrets/api-key" ]; then
        perms="$(stat -c '%a' "$ROOT_DIR/secrets/api-key" 2>/dev/null)"
        len="$(wc -c < "$ROOT_DIR/secrets/api-key" | tr -d ' ')"
        if [ "$perms" = "600" ]; then ok "API key: secrets/api-key 0600 (${len} bytes)"
        else warn "API key permissions $perms != 600"; fi
    else
        warn "API key absent (secrets/api-key) — run install.sh or create it"
    fi
else
    info "no .env in the checkout (repo dev mode: compose defaults apply)"
fi
container="$(sed -n 's/^EFESTOAI_CONTAINER_NAME=//p' "$ROOT_DIR/.env" 2>/dev/null | head -1)"
container="${container:-efestoai-qwen4}"
live="$(docker inspect -f '{{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container" 2>/dev/null || true)"
if [ -n "$live" ]; then info "container $container: $live"
else warn "container $container not found"; fi
echo
echo "--- Models ---"
for f in qwen.h8 tokenizer/tiktoken.model tokenizer/tokenizer_config.json; do
    d="$ROOT_DIR/models/$f"
    if [ -s "$d" ]; then
        ok "models/$f ($(stat -c %s "$d") bytes)"
    else
        warn "models/$f missing (run scripts/download-models.sh or install.sh)"
    fi
done
if [ -s "$ROOT_DIR/models/qwen.h8" ]; then
    magic="$(head -c 8 "$ROOT_DIR/models/qwen.h8")"
    [ "$magic" = "PRCH8F01" ] && ok "qwen.h8 magic PRCH8F01 (H8 format)" \
        || fail "qwen.h8 magic '$magic' != PRCH8F01"
fi
echo
echo "--- Existing services (must not be touched) ---"
docker ps --format '  {{.Names}}\t{{.Status}}\t{{.Ports}}' 2>/dev/null | head -20
echo
echo "=== Summary: $OK ok, $WARN warnings, $FAIL failures ==="
[ "$FAIL" -eq 0 ]