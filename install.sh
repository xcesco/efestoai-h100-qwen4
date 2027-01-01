#!/usr/bin/env bash
# =============================================================================
# efestoai-h100-qwen4 — one-command installer/updater
#
#   curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash
#
# Installs the published Docker image (xcesco/efestoai-h100-qwen4, digest-
# pinned) + the H8 FP8 checkpoint (EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2 on
# Hugging Face, pinned revision) into a self-contained directory. No clone,
# no build, no compilers, no global Python/PyTorch/HF CLI: the image is
# pulled by digest and the weights are fetched with plain curl.
#
# H100-ONLY distribution: linux/x86_64 + NVIDIA H100 (NVL/SXM/PCIe, Hopper
# sm_90a) + NVIDIA container runtime + driver R580+ (CUDA 13).
#
# Environment knobs:
#   EFESTOAI_RAW_BASE     distribution source (default: GitHub raw @ master)
#   EFESTOAI_SOURCE_REF   git ref under RAW_BASE (default master)
#   EFESTOAI_SOURCE_DIR   local dir with install-manifest.json +
#                         deploy/docker-compose.yml instead of fetching
#   EFESTOAI_HF_BASE      HF base URL (default https://huggingface.co)
#   EFESTOAI_HEALTH_WAIT  override the health-wait deadline (seconds)
#
# Exit codes: 0 ok / no-op; 1 failure (message + remediation on stderr);
# 2 usage error.
# =============================================================================
set -euo pipefail

SCRIPT_VERSION="1.1.0"
REPO="xcesco/efestoai-h100-qwen4"
SOURCE_REF="${EFESTOAI_SOURCE_REF:-master}"
RAW_BASE="${EFESTOAI_RAW_BASE:-https://raw.githubusercontent.com/$REPO/$SOURCE_REF}"
HF_BASE="${EFESTOAI_HF_BASE:-https://huggingface.co}"
# Pinned checksum of install-manifest.json at $SOURCE_REF. Release checklist
# (docs/release.md): regenerate the manifest, then update this constant in
# install.sh in the SAME commit.
MANIFEST_SHA256="0953399e077068a16f4ffba444cfff92090d69305fc567f099917278ee51656a"

# --- defaults (the validated §6 preset) --------------------------------------
DEF_DIR="./efestoai-h100-qwen4"
DEF_CONTAINER="efestoai-qwen4"
DEF_ALIAS="qwen4"
DEF_PORT="8000"
DEF_BIND="0.0.0.0"
DEF_SLOTS="4"
DEF_CAPACITY="1048576"
DEF_KV_DTYPE="fp8"
DEF_DRAFT=""            # empty = engine auto (DFlash2 integrated)
DEF_PROJECT="efestoai-qwen4"
DEF_GPU="all"
DEF_NODE_ID="h100-nvl"
DEF_HEALTH_INTERVAL="60s"
DEF_HEALTH_TIMEOUT="10s"
DEF_HEALTH_RETRIES="5"
DEF_HEALTH_START_PERIOD="900s"
DEF_RESTART="unless-stopped"
PAGE=256                 # engine cache.rs PAGE (KV pool geometry)
CAP_LIMIT=1048576        # engine cache.rs LIMIT (1<<20)

# --- globals -------------------------------------------------------------------
MODE="install"            # install | update | configure | check
TARGET_VERSION=""
NONINTERACTIVE=0
ASSUME_YES=0
DRY_RUN=0
NO_START=0
ROTATE_TOKEN=0
API_KEY_FILE=""
API_KEY_STDIN=0
SOURCE_DIR="${EFESTOAI_SOURCE_DIR:-}"
DIR_OPT=""
CONTAINER_OPT=""
PROJECT_OPT=""
ALIAS_OPT=""
PORT_OPT=""
BIND_OPT=""
SLOTS_OPT=""
CAPACITY_OPT=""
KV_OPT=""
DRAFT_OPT=""
DRAFT_SET=0
MODELS_DIR_OPT=""
SECRETS_DIR_OPT=""
GPU_OPT=""
PROTOCOL_OPT=""
TLS_CERT_OPT=""
TLS_KEY_OPT=""
TLS_HOST_OPT=""

# Resolved configuration (defaults -> state -> flags; flags win).
CFG_DIR=""
CFG_CONTAINER=""
CFG_ALIAS=""
CFG_PORT=""
CFG_BIND=""
CFG_SLOTS=""
CFG_CAPACITY=""
CFG_KV_DTYPE=""
CFG_DRAFT=""
CFG_PROJECT=""
CFG_MODELS_DIR=""
CFG_SECRETS_DIR=""
CFG_GPU=""
CFG_NODE_ID=""
CFG_UID=""
CFG_GID=""
CFG_PROTOCOL=""
CFG_TRANSPORT_VERSION=""
CFG_TOKEN=""
CFG_TOKEN_SOURCE=""       # preserved | file | stdin | tty | generated
CFG_RELEASE=""
CFG_IMAGE=""
CFG_IMAGE_DIGEST=""
CFG_IMAGE_REPO=""
CFG_STABLE=""

MANIFEST_FILE=""
COMPOSE_SRC=""
WORK_DIR=""
LOCK_DIR=""
WARN_COUNT=0

usage() {
    cat <<'EOF'
install.sh — one-command installer/updater for EfestoAI H100 Qwen4
(installs the published Docker image + the H8 FP8 checkpoint; H100-only:
linux/x86_64, Hopper sm_90a, NVIDIA runtime, driver R580+).

Usage:
  curl -fsSL https://raw.githubusercontent.com/xcesco/efestoai-h100-qwen4/master/install.sh | bash [OPTIONS]
  bash install.sh [OPTIONS]

Modes:
  (default)        Fresh install; on re-run, idempotent resync: the token,
                   customisations and unchanged weights are preserved, and
                   you are asked before the existing config is altered.
  --update         Transactional update to the stable release (or --version):
                   back up config, fetch/verify artifacts BEFORE stopping the
                   service, recreate, health + smoke, automatic rollback on
                   failure. Same version => no-op (no restart).
  --reconfigure    Change only gateway transport (no engine restart on a
                   transport-capable installation). Use --http or --https.
  --configure      Reconfigure an existing install (port/slots/capacity/bind/
                   alias/kv-dtype/draft; prompts preselect the current
                   values; the matching options apply unattended). Preserves
                   the token, the models and the install dir.
  --check          Preflight + status report only (non-mutating).
  --dry-run        Print the plan of a mutating run (non-mutating).

Release selection:
  --version V      Install/update to a specific manifest release (e.g.
                   1.0.1). Fails clearly on unknown/incomplete releases.
                   Default: the manifest's stable release.

Options (non-secret parameters; the token is NOT an option — see below):
  --dir DIR             Installation directory (default ./efestoai-h100-qwen4)
  --container-name N    Container name (default efestoai-qwen4)
  --project-name P      Compose project name (default efestoai-qwen4)
  --alias A             Model alias served by the API (default qwen4)
  --port P              Host gateway port (default 8000)
  --http                Plain HTTP (default on transport-capable new installs).
  --https               HTTPS; preserve or generate a persistent certificate.
  --tls-cert F          Custom certificate/full chain PEM (with --tls-key).
  --tls-key F           Custom unencrypted private key PEM (with --tls-cert).
  --tls-hostname H      Additional DNS name for a new self-signed certificate.
  --bind B              Host bind address (default 0.0.0.0; auth is always
                        on). Use 127.0.0.1 for localhost-only access.
  --slots N             Concurrent KV contexts (default 4, range 1-256)
  --capacity N          Total paged-KV pool in tokens, shared by all slots
                        AND the per-request context limit (default 1048576;
                        multiple of 256, <= 1048576, >= slots*256).
                        Fair-share per slot = N/slots (262144 at defaults).
  --kv-dtype D          KV cache dtype: fp8 (default, E4M3) | bf16
  --draft N             DFlash2 speculation: unset/empty = engine auto
                        (validated default); 0 = off; 1..7 = fixed depth.
  --models-dir D        Models directory (default <dir>/models; relative
                        paths resolve against the installation directory)
  --secrets-dir D       Secrets directory (default <dir>/secrets)
  --gpu DEVS            NVIDIA_VISIBLE_DEVICES (default all)
  --no-start            Install/prepare without (re)starting the service.
  --non-interactive     No prompts: defaults + explicit options only.
  -y, --yes             Non-interactive + accept all defaults/confirmations.
  --check / --dry-run   Non-mutating modes (see above).
  --api-key-file F      Read the API token from file F (first line).
  --api-key-stdin       Read the API token from stdin (single line). Note:
                        with `curl | bash` stdin carries the script itself —
                        prefer --api-key-file or the tty prompt.
  --rotate-token        Generate a fresh 256-bit token (else the existing
                        generated/preserved token is kept). The gateway
                        hot-reloads it (no restart, no KV-cache loss).
  --source-dir DIR      Use a local DIR containing install-manifest.json and
                        deploy/docker-compose.yml instead of fetching from
                        the distribution source (testing / offline).
  -h, --help            This help.

Token: generated automatically (openssl rand -hex 32) when absent; read from
a tty (not echoed), --api-key-file or --api-key-stdin otherwise. Never
logged or passed in argv; stored in secrets/api-key (0600). Newly generated
keys are shown once on the interactive terminal after success.

Layout (installation directory):
  docker-compose.yml   deploy compose (release artifact, digest-pinned image)
  .env                 generated configuration (no secrets)
  install-manifest.json  the release manifest (pins)
  .installer-state     machine-readable install record (no secrets)
  models/qwen.h8       H8 FP8 checkpoint (73.32 GiB, sha256-verified)
  models/tokenizer/    tiktoken.model + tokenizer_config.json
  secrets/api-key      256-bit API token (0600, hot-reloadable)

Exit codes: 0 ok / no-op; 1 failure (message + remediation on stderr);
2 usage error.
EOF
}

# --- logging -------------------------------------------------------------------
log()  { printf '%s\n' "$*"; }
step() { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; WARN_COUNT=$((WARN_COUNT + 1)); }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# --- argument parsing -------------------------------------------------------------
need_value() { # <remaining-args> <option-name> — exit 2 on a missing value
    [ "$1" -ge 2 ] || { printf 'ERROR: %s needs a value (see --help)\n' "$2" >&2; exit 2; }
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            -h|--help) usage; exit 0 ;;
            --update) MODE="update" ;;
            --configure) MODE="configure" ;;
            --reconfigure) MODE="transport" ;;
            --http|--https)
                local scheme="${1#--}"
                [ -z "$PROTOCOL_OPT" ] || [ "$PROTOCOL_OPT" = "$scheme" ] || die "conflicting protocol flags"
                PROTOCOL_OPT="$scheme" ;;
            --tls-cert) need_value $# "$1"; TLS_CERT_OPT="$2"; shift ;;
            --tls-key) need_value $# "$1"; TLS_KEY_OPT="$2"; shift ;;
            --tls-hostname) need_value $# "$1"; TLS_HOST_OPT="$2"; shift ;;
            --check) MODE="check" ;;
            --dry-run) DRY_RUN=1 ;;
            --no-start) NO_START=1 ;;
            --non-interactive) NONINTERACTIVE=1 ;;
            -y|--yes) NONINTERACTIVE=1; ASSUME_YES=1 ;;
            --rotate-token) ROTATE_TOKEN=1 ;;
            --api-key-stdin) API_KEY_STDIN=1 ;;
            --version)
                need_value $# "--version"; TARGET_VERSION="$2"; shift ;;
            --dir)
                need_value $# "--dir"; DIR_OPT="$2"; shift ;;
            --container-name)
                need_value $# "--container-name"; CONTAINER_OPT="$2"; shift ;;
            --project-name)
                need_value $# "--project-name"; PROJECT_OPT="$2"; shift ;;
            --alias)
                need_value $# "--alias"; ALIAS_OPT="$2"; shift ;;
            --port)
                need_value $# "--port"; PORT_OPT="$2"; shift ;;
            --bind)
                need_value $# "--bind"; BIND_OPT="$2"; shift ;;
            --slots)
                need_value $# "--slots"; SLOTS_OPT="$2"; shift ;;
            --capacity)
                need_value $# "--capacity"; CAPACITY_OPT="$2"; shift ;;
            --kv-dtype)
                need_value $# "--kv-dtype"; KV_OPT="$2"; shift ;;
            --draft)
                need_value $# "--draft"; DRAFT_OPT="$2"; DRAFT_SET=1; shift ;;
            --models-dir)
                need_value $# "--models-dir"; MODELS_DIR_OPT="$2"; shift ;;
            --secrets-dir)
                need_value $# "--secrets-dir"; SECRETS_DIR_OPT="$2"; shift ;;
            --gpu)
                need_value $# "--gpu"; GPU_OPT="$2"; shift ;;
            --api-key-file)
                need_value $# "--api-key-file"; API_KEY_FILE="$2"; shift ;;
            --source-dir)
                need_value $# "--source-dir"; SOURCE_DIR="$2"; shift ;;
            *) die "unknown option: $1 (see --help)" ;;
        esac
        shift
    done
}

# --- manifest access (jq preferred, python3 fallback; nothing else required) -----
need_json_tool() {
    command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1 ||
        die "install-manifest.json needs jq or python3 to be parsed (neither found); install one of them"
}

# m_get <jq-expr> <key>... — scalar lookup; the python fallback walks the keys.
m_get() {
    local expr="$1"; shift
    if command -v jq >/dev/null 2>&1; then
        jq -r "$expr" "$MANIFEST_FILE"
    else
        python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1]))
for k in sys.argv[2:]:
    if isinstance(d, list):
        d = d[int(k)]
    elif k in d:
        d = d[k]
    else:
        print("null"); sys.exit(0)
if isinstance(d, (dict, list)):
    print(json.dumps(d))
else:
    print(d)
' "$MANIFEST_FILE" "$@"
    fi
}

# m_rel_field <key> — a scalar field of the selected release.
m_rel_field() {
    m_get ".releases[\"$CFG_RELEASE\"].$1" releases "$CFG_RELEASE" "$1"
}

# m_files — "<model>\t<relpath>\t<size>\t<sha256>" per release file.
m_files() {
    if command -v jq >/dev/null 2>&1; then
        jq -r ".releases[\"$CFG_RELEASE\"].models | to_entries[] as \$m |
               \$m.value.files | to_entries[] |
               \"\(\$m.key)\t\(.key)\t\(.value.size)\t\(.value.sha256)\"" "$MANIFEST_FILE"
    else
        # Double-quoted shell string: python f-strings use double quotes with
        # single-quoted subscripts (valid pre-3.12); \t passes through.
        python3 -I -c "
import json, sys
d = json.load(open(sys.argv[1]))
rel = d['releases'][sys.argv[2]]
for name, m in rel.get('models', {}).items():
    for path, f in m.get('files', {}).items():
        print(f\"{name}\t{path}\t{f['size']}\t{f['sha256']}\")
" "$MANIFEST_FILE" "$CFG_RELEASE"
    fi
}

# m_model_name — the (single) release model name.
m_model_name() {
    if command -v jq >/dev/null 2>&1; then
        jq -r ".releases[\"$CFG_RELEASE\"].models | keys[0]" "$MANIFEST_FILE"
    else
        python3 -I -c "
import json, sys
d = json.load(open(sys.argv[1]))
rel = d['releases'][sys.argv[2]]
print(next(iter(rel.get('models', {}))))
" "$MANIFEST_FILE" "$CFG_RELEASE"
    fi
}

# m_model_meta <field> — repo/revision/role of the (single) release model.
# The fallback walks SIMPLE key paths only (no jq pipes), so the model name
# is resolved first via m_model_name.
m_model_meta() {
    local name; name="$(m_model_name)"
    m_get ".releases[\"$CFG_RELEASE\"].models[\"$name\"].$1" \
        releases "$CFG_RELEASE" models "$name" "$1"
}

# --- misc helpers ------------------------------------------------------------------
sha_of() { sha256sum "$1" | awk '{print $1}'; }

# env_get <KEY> — read a value from the install .env (empty if absent).
env_get() {
    [ -n "$CFG_DIR" ] && [ -f "$CFG_DIR/.env" ] || return 0
    sed -n "s/^$1=//p" "$CFG_DIR/.env" | head -1
}

state_file() { printf '%s/.installer-state' "$1"; }

state_get() { # <key> — value from the install state (empty if absent; rc 0)
    local f; f="$(state_file "$CFG_DIR")"
    if [ -f "$f" ]; then
        sed -n "s/^$1=//p" "$f" | head -1
    fi
    return 0
}

state_set() { # <file> <key> <value> — upsert one line into the install state
    local f="$1" k="$2" v="$3"
    [ -f "$f" ] || : > "$f"
    if grep -q "^$k=" "$f" 2>/dev/null; then
        sed -i "s|^$k=.*|$k=$v|" "$f"
    else
        printf '%s=%s\n' "$k" "$v" >> "$f"
    fi
}

# load_state <dir> — populates CFG_* from .installer-state; rc 1 if absent.
load_state() {
    local f; f="$(state_file "$1")"
    [ -f "$f" ] || return 1
    CFG_DIR="$1"
    CFG_CONTAINER="$(state_get container_name)"
    CFG_ALIAS="$(state_get alias)"
    CFG_PORT="$(state_get port)"
    CFG_BIND="$(state_get bind)"
    CFG_SLOTS="$(state_get slots)"
    CFG_CAPACITY="$(state_get capacity)"
    CFG_KV_DTYPE="$(state_get kv_dtype)"
    CFG_DRAFT="$(state_get draft)"
    CFG_PROJECT="$(state_get project_name)"
    CFG_MODELS_DIR="$(state_get models_dir)"
    CFG_SECRETS_DIR="$(state_get secrets_dir)"
    CFG_GPU="$(state_get gpu)"
    CFG_NODE_ID="$(state_get node_id)"
    CFG_UID="$(state_get uid)"
    CFG_GID="$(state_get gid)"
    CFG_RELEASE="$(state_get release)"
    CFG_PROTOCOL="$(state_get protocol)"
    CFG_PROTOCOL="${CFG_PROTOCOL:-https}"
    # The installed .env may have been edited deliberately; use its literal
    # settings rather than sourcing shell code or reverting them to old state.
    local pair key var value
    for pair in EFESTOAI_CONTAINER_NAME:CFG_CONTAINER EFESTOAI_MODEL_ALIAS:CFG_ALIAS EFESTOAI_PORT:CFG_PORT EFESTOAI_BIND:CFG_BIND PERENCE_SLOTS:CFG_SLOTS PERENCE_CAPACITY:CFG_CAPACITY PERENCE_KV_DTYPE:CFG_KV_DTYPE PERENCE_DRAFT:CFG_DRAFT EFESTOAI_PROJECT_NAME:CFG_PROJECT EFESTOAI_MODELS_DIR:CFG_MODELS_DIR EFESTOAI_SECRETS_DIR:CFG_SECRETS_DIR NVIDIA_VISIBLE_DEVICES:CFG_GPU EFESTOAI_NODE_ID:CFG_NODE_ID EFESTOAI_UID:CFG_UID EFESTOAI_GID:CFG_GID; do
        key="${pair%%:*}"; var="${pair#*:}"
        if [ -f "$CFG_DIR/.env" ] && grep -q "^$key=" "$CFG_DIR/.env"; then
            value="$(env_get "$key")"
            case "$value" in
                \"*\") value="${value:1:${#value}-2}" ;;
                \'*\') value="${value:1:${#value}-2}" ;;
            esac
            printf -v "$var" '%s' "$value"
        fi
    done
    return 0
}

# have_tty — /dev/tty exists as a device node even without a controlling
# terminal (nohup, cron, CI): test openability, not existence.
have_tty() { (exec 9<>/dev/tty) 2>/dev/null; }

# port_conflict <port> — rc 0 when 127.0.0.1:<port> is occupied by
# something OTHER than the install's own container (which legitimately
# republishes the port on --update/--configure). `docker port` prints
# "8000/tcp -> 0.0.0.0:PORT": the published port is the line END.
port_conflict() {
    local p="$1"
    docker port "$CFG_CONTAINER" 2>/dev/null | grep -qE ":$p\$" && return 1
    (exec 3<>"/dev/tcp/127.0.0.1/$p") 2>/dev/null || return 1
    exec 3>&- 3<&- || true
    return 0
}

# prompt <var> <question> <default> — tty prompt; empty answer keeps default.
# With `curl | bash` stdin is the script: prompts read /dev/tty when present.
prompt() {
    local __var="$1" __q="$2" __d="$3" __reply=""
    [ "$NONINTERACTIVE" = 1 ] && { printf -v "$__var" '%s' "$__d"; return 0; }
    if have_tty; then
        printf '%s [%s]: ' "$__q" "$__d" > /dev/tty
        IFS= read -r __reply < /dev/tty || __reply=""
    fi
    [ -n "$__reply" ] || __reply="$__d"
    printf -v "$__var" '%s' "$__reply"
}

confirm() { # <question> <default-yn> — tty confirmation
    local __q="$1" __d="$2" __reply=""
    [ "$ASSUME_YES" = 1 ] && return 0
    [ "$NONINTERACTIVE" = 1 ] && { [ "$__d" = y ] && return 0 || return 1; }
    if have_tty; then
        printf '%s [Y/n]: ' "$__q" > /dev/tty
        IFS= read -r __reply < /dev/tty || __reply=""
    fi
    case "${__reply:-$__d}" in
        n|N|no) return 1 ;;
        *) return 0 ;;
    esac
}

# --- preflight ----------------------------------------------------------------------
preflight() {
    step "preflight (H100-only distribution)"

    # OS + architecture: linux/x86_64 ONLY (the image is single-arch amd64).
    [ "$(uname -s)" = "Linux" ] || die "Linux required (found $(uname -s))"
    case "$(uname -m)" in
        x86_64) : ;;
        aarch64|arm64)
            die "H100-only distribution: linux/amd64 required (found $(uname -m) — the EfestoAI Thor/Jetson distribution lives in efestoai-thor-qwen4)" ;;
        *) die "H100-only distribution: linux/amd64 required (found $(uname -m))" ;;
    esac

    # Commands.
    local c missing=""
    for c in docker curl openssl sha256sum awk sed grep mktemp; do
        command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
    done
    [ -z "$missing" ] || die "missing commands:$missing"
    need_json_tool

    # Docker daemon + compose v2 + NVIDIA runtime.
    docker info >/dev/null 2>&1 || die "docker daemon not reachable (install/start docker; is the user in the docker group?)"
    docker compose version >/dev/null 2>&1 || die "docker compose v2 plugin not found (install docker-compose-plugin)"
    docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q '"nvidia"' ||
        warn "nvidia container runtime not registered in docker info — GPU access may fail (nvidia-ctk runtime configure --runtime=docker && systemctl restart docker)"

    # GPU: must be an H100 (NVL/SXM/PCIe), driver R580+ (CUDA 13).
    # EFESTOAI_PREFLIGHT_GPU=warn downgrades the hard failure (test hosts,
    # build machines with a different NVIDIA GPU running --check).
    if command -v nvidia-smi >/dev/null 2>&1; then
        local gpu_name gpu_miB driver drv_major
        gpu_name="$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1 || true)"
        case "$gpu_name" in
            *H100*) : ;;
            "") warn "nvidia-smi returned no GPU name — GPU not verified (continuing)" ;;
            *)
                if [ "${EFESTOAI_PREFLIGHT_GPU:-die}" = "warn" ]; then
                    warn "found '$gpu_name' (not an H100) — GPU check downgraded to a warning"
                else
                    die "H100-only distribution (found '$gpu_name' — EFESTOAI_PREFLIGHT_GPU=warn downgrades this check)"
                fi ;;
        esac
        gpu_miB="$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1 || echo 0)"
        if [ "${gpu_miB:-0}" -lt 79000 ] 2>/dev/null; then
            warn "GPU VRAM ${gpu_miB} MiB < 79000 MiB — the full preset (slots 4 / capacity 1048576 / kv fp8) reserves ~47 GiB; a smaller H100 variant or reduced capacity may be needed"
        fi
        driver="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1 || true)"
        drv_major="${driver%%.*}"
        if [ -n "$driver" ] && [ "${drv_major:-0}" -lt 580 ] 2>/dev/null; then
            die "driver R580+ required (CUDA 13 compatible; found $driver)"
        fi
        log "  gpu: ${gpu_name:-?} (${gpu_miB:-?} MiB), driver ${driver:-?}"
    else
        warn "nvidia-smi not found — GPU/driver not verified (expected inside a container or before driver install)"
    fi

    # RAM: PLE n-gram table (38.15 GiB) is host-resident; 48 GiB recommended.
    local ram_gib
    ram_gib="$(awk '/MemTotal/ {printf "%d", $2/1048576}' /proc/meminfo 2>/dev/null || echo 0)"
    if [ "${ram_gib:-0}" -lt 48 ] 2>/dev/null; then
        warn "host RAM ${ram_gib} GiB < 48 GiB recommended (the PLE n-gram table is host-resident; it may swap or OOM)"
    else
        log "  ram: ${ram_gib} GiB"
    fi

    # Port availability (the gateway binds HOST:PORT) — see port_conflict.
    port_conflict "$CFG_PORT" &&
        die "port $CFG_PORT is already in use on 127.0.0.1 (pick another with --port, or stop the occupying service)"

    # Free space on the models filesystem. --check must stay non-mutating,
    # so we do NOT mkdir $CFG_MODELS_DIR here; GNU df errors on a
    # non-existent path, hence walk up to the nearest existing ancestor.
    # Disk: weights + headroom on the models filesystem (image sizes are
    # informational — docker pulls onto its own root). floor() keeps the
    # jq branch identical to the python fallback's int().
    local min_free free_gib p="$CFG_MODELS_DIR"
    while [ ! -d "$p" ] && [ "$p" != "/" ]; do p="$(dirname "$p")"; done
    if command -v jq >/dev/null 2>&1; then
        min_free="$(jq -r "(.releases[\"${CFG_RELEASE}\"].disk.weights_gib + .releases[\"${CFG_RELEASE}\"].disk.headroom_gib) | floor" "$MANIFEST_FILE")"
    else
        min_free="$(python3 -I -c '
import json,sys
d=json.load(open(sys.argv[1]))
disk=d["releases"][sys.argv[2]]["disk"]
print(int(disk["weights_gib"]+disk["headroom_gib"]))
' "$MANIFEST_FILE" "$CFG_RELEASE")"
    fi
    free_gib="$(df -Pk "$p" 2>/dev/null | awk 'NR==2 {printf "%d", $4/1048576}')"
    if [ -n "$free_gib" ] && [ "$free_gib" -lt "${min_free:-84}" ] 2>/dev/null; then
        die "only ${free_gib} GiB free on the models filesystem — need ~${min_free} GiB (weights + headroom from the manifest); free space or move the install with --dir/--models-dir"
    fi
    log "  disk: ${free_gib:-?} GiB free on the models filesystem (need ~${min_free:-84} GiB)"

    # Geometry validation (engine cache.rs: slots 1..=256, capacity multiple
    # of PAGE in [slots*PAGE, LIMIT]).
    [ "$CFG_SLOTS" -ge 1 ] && [ "$CFG_SLOTS" -le 256 ] 2>/dev/null ||
        die "--slots must be 1..256 (got '$CFG_SLOTS')"
    [ $((CFG_CAPACITY % PAGE)) -eq 0 ] 2>/dev/null ||
        die "--capacity must be a multiple of $PAGE (got '$CFG_CAPACITY')"
    [ "$CFG_CAPACITY" -ge $((CFG_SLOTS * PAGE)) ] && [ "$CFG_CAPACITY" -le "$CAP_LIMIT" ] 2>/dev/null ||
        die "--capacity must be in [$((CFG_SLOTS * PAGE)), $CAP_LIMIT] for $CFG_SLOTS slots (got '$CFG_CAPACITY')"
    case "$CFG_KV_DTYPE" in
        fp8|bf16) : ;;
        *) die "--kv-dtype must be fp8 or bf16 (got '$CFG_KV_DTYPE')" ;;
    esac
    if [ -n "$CFG_DRAFT" ]; then
        case "$CFG_DRAFT" in
            ''|*[!0-9]*) die "--draft must be an integer 0..7 or empty for auto (got '$CFG_DRAFT')" ;;
            *) [ "$CFG_DRAFT" -le 7 ] || die "--draft must be 0..7 (got '$CFG_DRAFT')" ;;
        esac
    fi
    log "  geometry: slots=$CFG_SLOTS capacity=$CFG_CAPACITY (fair-share $((CFG_CAPACITY / CFG_SLOTS))/slot) kv=$CFG_KV_DTYPE draft=${CFG_DRAFT:-auto}"
    return 0
}

# --- manifest fetch ------------------------------------------------------------------
fetch_manifest() {
    WORK_DIR="$(mktemp -d)"
    if [ -n "$SOURCE_DIR" ]; then
        [ -f "$SOURCE_DIR/install-manifest.json" ] ||
            die "--source-dir $SOURCE_DIR has no install-manifest.json"
        MANIFEST_FILE="$WORK_DIR/install-manifest.json"
        cp "$SOURCE_DIR/install-manifest.json" "$MANIFEST_FILE"
        COMPOSE_SRC="$SOURCE_DIR/deploy/docker-compose.yml"
        [ -f "$COMPOSE_SRC" ] || die "--source-dir $SOURCE_DIR has no deploy/docker-compose.yml"
        log "manifest: local source dir $SOURCE_DIR"
    else
        MANIFEST_FILE="$WORK_DIR/install-manifest.json"
        step "fetching install-manifest.json ($RAW_BASE)"
        curl -fsSL -o "$MANIFEST_FILE" "$RAW_BASE/install-manifest.json" ||
            die "fetch failed: $RAW_BASE/install-manifest.json (network? SOURCE_REF=$SOURCE_REF?)"
        local sum
        sum="$(sha_of "$MANIFEST_FILE")"
        if [ "$MANIFEST_SHA256" != "db6010180f64e1bc806a58a88a4833090ab9112059a5dc7436605fcbcd391ef2" ] && [ "$sum" != "$MANIFEST_SHA256" ]; then
            die "install-manifest.json sha256 mismatch (got $sum, pinned $MANIFEST_SHA256 — the pin in install.sh and the manifest must move in the same commit)"
        fi
        COMPOSE_SRC="$WORK_DIR/docker-compose.yml"
        curl -fsSL -o "$COMPOSE_SRC" "$RAW_BASE/deploy/docker-compose.yml" ||
            die "fetch failed: $RAW_BASE/deploy/docker-compose.yml"
        log "manifest: $RAW_BASE (sha256 ${sum:0:12}…)"
    fi
    # Resolve release capability before choosing the compose artifact. Old
    # published images cannot interpret gateway-transport or HTTP.
    CFG_STABLE="$(m_get .stable stable)"
    CFG_RELEASE="${TARGET_VERSION:-$CFG_STABLE}"
    [ -n "$CFG_RELEASE" ] && [ "$CFG_RELEASE" != "null" ] ||
        die "manifest has no stable release"
    m_rel_field image_digest | grep -q '^sha256:' ||
        die "release $CFG_RELEASE is incomplete (no image_digest)"
    m_rel_field image_repo | grep -q '/' ||
        die "release $CFG_RELEASE is incomplete (no image_repo)"
    m_files | grep -q . ||
        die "release $CFG_RELEASE is incomplete (no model files)"
    CFG_TRANSPORT_VERSION="$(m_rel_field gateway_transport_version)"
    [ "$CFG_TRANSPORT_VERSION" = 1 ] || CFG_TRANSPORT_VERSION=0
    local pinned compose_sum
    if [ "$CFG_TRANSPORT_VERSION" = 1 ]; then
        pinned="$(m_get .compose_sha256 compose_sha256)"
    else
        pinned="$(m_get .legacy_compose_sha256 legacy_compose_sha256)"
        if [ -n "$SOURCE_DIR" ]; then
            COMPOSE_SRC="$SOURCE_DIR/deploy/docker-compose.legacy.yml"
        else
            COMPOSE_SRC="$WORK_DIR/docker-compose.legacy.yml"
            curl -fsSL -o "$COMPOSE_SRC" "$RAW_BASE/deploy/docker-compose.legacy.yml" ||
                die "cannot fetch legacy compose for $CFG_RELEASE"
        fi
    fi
    [ -f "$COMPOSE_SRC" ] || die "missing compose artifact for $CFG_RELEASE"
    compose_sum="$(sha_of "$COMPOSE_SRC")"
    [ "$pinned" = "$compose_sum" ] ||
        die "deploy compose checksum mismatch (got $compose_sum, pinned $pinned)"
    log "release: $CFG_RELEASE (stable: $CFG_STABLE)"
    return 0
}

# resolve_dirs — absolutize the install dir and derive the models/secrets
# directories (explicit option -> state -> <dir>/models|secrets; relative
# options resolve against the install dir). Called ONCE, after the config
# is final (flags included).
resolve_dirs() {
    case "$CFG_DIR" in /*) : ;; *) CFG_DIR="$(pwd)/$CFG_DIR" ;; esac
    CFG_DIR="$(printf '%s' "$CFG_DIR" | sed 's|/\./|/|g')"
    CFG_MODELS_DIR="${MODELS_DIR_OPT:-}"
    [ -n "$CFG_MODELS_DIR" ] || CFG_MODELS_DIR="$(state_get models_dir)"
    [ -n "$CFG_MODELS_DIR" ] || CFG_MODELS_DIR="$CFG_DIR/models"
    case "$CFG_MODELS_DIR" in
        /*) : ;;
        *) CFG_MODELS_DIR="$CFG_DIR/$CFG_MODELS_DIR" ;;
    esac
    CFG_SECRETS_DIR="${SECRETS_DIR_OPT:-}"
    [ -n "$CFG_SECRETS_DIR" ] || CFG_SECRETS_DIR="$(state_get secrets_dir)"
    [ -n "$CFG_SECRETS_DIR" ] || CFG_SECRETS_DIR="$CFG_DIR/secrets"
    case "$CFG_SECRETS_DIR" in
        /*) : ;;
        *) CFG_SECRETS_DIR="$CFG_DIR/$CFG_SECRETS_DIR" ;;
    esac
    CFG_MODELS_DIR="$(printf '%s' "$CFG_MODELS_DIR" | sed 's|/\./|/|g')"
    CFG_SECRETS_DIR="$(printf '%s' "$CFG_SECRETS_DIR" | sed 's|/\./|/|g')"
    return 0
}

# --- config resolution ----------------------------------------------------------------
resolve_config() {
    CFG_UID="$(id -u)"
    CFG_GID="$(id -g)"

    local had_state=0 prev_dir="" selected_release="$CFG_RELEASE"
    if load_state "${DIR_OPT:-$DEF_DIR}"; then had_state=1; prev_dir="$CFG_DIR"; fi
    # Re-run with an explicit --dir overrides the state dir.
    if [ -n "$DIR_OPT" ]; then
        CFG_DIR="$DIR_OPT"
        had_state=0
        load_state "$CFG_DIR" && had_state=1
    fi

    if [ "$had_state" = 1 ] && [ "$MODE" != "install" ]; then
        # update/configure/check: state is the baseline; flags override below.
        :
    elif [ "$had_state" = 1 ]; then
        # Re-run of a fresh install: keep the existing config unless a tty
        # operator asks to change it.
        step "existing install detected at $CFG_DIR (release ${CFG_RELEASE:-?})"
        if confirm "keep the current configuration?" y; then
            :
        else
            had_state=0
        fi
    fi
    if [ "$had_state" = 0 ]; then
        # "Change the configuration" on an existing install keeps its directory
        # (only an explicit --dir moves it); a true fresh install uses DEF_DIR.
        CFG_DIR="${DIR_OPT:-${prev_dir:-$DEF_DIR}}"
        CFG_CONTAINER="${CONTAINER_OPT:-$DEF_CONTAINER}"
        CFG_ALIAS="${ALIAS_OPT:-$DEF_ALIAS}"
        CFG_PORT="${PORT_OPT:-$DEF_PORT}"
        CFG_BIND="${BIND_OPT:-$DEF_BIND}"
        CFG_SLOTS="${SLOTS_OPT:-$DEF_SLOTS}"
        CFG_CAPACITY="${CAPACITY_OPT:-$DEF_CAPACITY}"
        CFG_KV_DTYPE="${KV_OPT:-$DEF_KV_DTYPE}"
        CFG_DRAFT="$DEF_DRAFT"
        [ "$DRAFT_SET" = 0 ] || CFG_DRAFT="$DRAFT_OPT"
        CFG_PROJECT="${PROJECT_OPT:-$DEF_PROJECT}"
        CFG_GPU="${GPU_OPT:-$DEF_GPU}"
        CFG_NODE_ID="$DEF_NODE_ID"
        if [ "$CFG_TRANSPORT_VERSION" = 1 ]; then CFG_PROTOCOL=http; else CFG_PROTOCOL=https; fi
    else
        CFG_CONTAINER="${CONTAINER_OPT:-$CFG_CONTAINER}"
        CFG_ALIAS="${ALIAS_OPT:-$CFG_ALIAS}"
        CFG_PORT="${PORT_OPT:-$CFG_PORT}"
        CFG_BIND="${BIND_OPT:-$CFG_BIND}"
        CFG_SLOTS="${SLOTS_OPT:-$CFG_SLOTS}"
        CFG_CAPACITY="${CAPACITY_OPT:-$CFG_CAPACITY}"
        CFG_KV_DTYPE="${KV_OPT:-$CFG_KV_DTYPE}"
        [ "$DRAFT_SET" = 0 ] || CFG_DRAFT="$DRAFT_OPT"
        CFG_PROJECT="${PROJECT_OPT:-$CFG_PROJECT}"
        CFG_GPU="${GPU_OPT:-$CFG_GPU}"
        CFG_NODE_ID="$DEF_NODE_ID"
    fi

    CFG_RELEASE="$selected_release"
    # Legacy installs default to HTTPS even after a release upgrade.
    [ -z "$prev_dir" ] || CFG_PROTOCOL="$(state_get protocol)"
    CFG_PROTOCOL="${CFG_PROTOCOL:-https}"
    resolve_protocol_flags

    # Interactive prompts (fresh install / configure on a tty only).
    if [ "$NONINTERACTIVE" != 1 ] && [ "$MODE" != "check" ]; then
        if [ "$had_state" = 0 ]; then
            step "configuration (Enter = default)"
            prompt CFG_DIR     "install directory"        "$CFG_DIR"
            prompt CFG_PORT     "gateway port"            "$CFG_PORT"
            prompt CFG_SLOTS    "concurrent slots"       "$CFG_SLOTS"
            prompt CFG_CAPACITY "KV pool capacity (tokens)" "$CFG_CAPACITY"
            prompt CFG_BIND     "bind address (0.0.0.0 = LAN, auth on)" "$CFG_BIND"
        elif [ "$MODE" = "configure" ]; then
            step "reconfiguration (Enter = current value)"
            prompt CFG_PORT     "gateway port"            "$CFG_PORT"
            prompt CFG_SLOTS    "concurrent slots"       "$CFG_SLOTS"
            prompt CFG_CAPACITY "KV pool capacity (tokens)" "$CFG_CAPACITY"
            prompt CFG_BIND     "bind address"           "$CFG_BIND"
            prompt CFG_ALIAS    "served model alias"     "$CFG_ALIAS"
        fi
    fi

    # Flags always win (they were applied above; re-apply for the prompted path).
    [ -n "$DIR_OPT" ]        && CFG_DIR="$DIR_OPT"
    [ -n "$PORT_OPT" ]       && CFG_PORT="$PORT_OPT"
    [ -n "$SLOTS_OPT" ]      && CFG_SLOTS="$SLOTS_OPT"
    [ -n "$CAPACITY_OPT" ]   && CFG_CAPACITY="$CAPACITY_OPT"
    [ -n "$BIND_OPT" ]       && CFG_BIND="$BIND_OPT"
    [ -n "$ALIAS_OPT" ]      && CFG_ALIAS="$ALIAS_OPT"
    [ -n "$CONTAINER_OPT" ]  && CFG_CONTAINER="$CONTAINER_OPT"
    [ -n "$PROJECT_OPT" ]    && CFG_PROJECT="$PROJECT_OPT"
    [ -n "$KV_OPT" ]         && CFG_KV_DTYPE="$KV_OPT"
    [ "$DRAFT_SET" = 1 ]      && CFG_DRAFT="$DRAFT_OPT"
    [ -n "$GPU_OPT" ]        && CFG_GPU="$GPU_OPT"

    [ -n "$CFG_DIR" ] || die "internal: CFG_DIR empty"
    resolve_dirs
    log "config: dir=$CFG_DIR container=$CFG_CONTAINER port=$CFG_PORT bind=$CFG_BIND protocol=$CFG_PROTOCOL slots=$CFG_SLOTS capacity=$CFG_CAPACITY kv=$CFG_KV_DTYPE draft=${CFG_DRAFT:-auto} alias=$CFG_ALIAS models=$CFG_MODELS_DIR"
    return 0
}

# --- gateway transport ----------------------------------------------------------------
resolve_protocol_flags() {
    if [ -n "$TLS_CERT_OPT" ] || [ -n "$TLS_KEY_OPT" ]; then
        [ -n "$TLS_CERT_OPT" ] && [ -n "$TLS_KEY_OPT" ] || die "--tls-cert and --tls-key must be supplied together"
        [ "$PROTOCOL_OPT" != http ] || die "custom TLS material cannot be used with --http"
        PROTOCOL_OPT=https
    fi
    if [ -n "$TLS_HOST_OPT" ]; then
        [ "$PROTOCOL_OPT" != http ] || die "--tls-hostname requires HTTPS"
        [[ "$TLS_HOST_OPT" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die "invalid TLS hostname"
        PROTOCOL_OPT=https
    fi
    CFG_PROTOCOL="${PROTOCOL_OPT:-${CFG_PROTOCOL:-https}}"
    case "$CFG_PROTOCOL" in http|https) ;; *) die "invalid protocol in install state";; esac
    if [ "$CFG_TRANSPORT_VERSION" != 1 ]; then
        [ "$CFG_PROTOCOL" = https ] && [ -z "$TLS_CERT_OPT" ] && [ -z "$TLS_HOST_OPT" ] ||
            die "release $CFG_RELEASE does not support configurable transport; migrate to a published transport-capable release"
    fi
    if [ "$CFG_PROTOCOL" = http ]; then
        warn "HTTP is unencrypted: API keys, prompts, and replies are transmitted in clear text. Use only a protected network or trusted TLS proxy."
    fi
}

validate_tls_pair() {
    local cert="$1" key="$2" start end now certpub keypub
    [ -s "$cert" ] && [ -r "$cert" ] && [ -s "$key" ] && [ -r "$key" ] || return 1
    start=$(openssl x509 -in "$cert" -noout -startdate) || return 1
    end=$(openssl x509 -in "$cert" -noout -enddate) || return 1
    start=$(date -u -d "${start#notBefore=}" +%s) || return 1
    end=$(date -u -d "${end#notAfter=}" +%s) || return 1
    now=$(date -u +%s)
    [ "$now" -ge "$start" ] && [ "$now" -lt "$end" ] || return 1
    certpub=$(openssl x509 -in "$cert" -noout -pubkey) || return 1
    keypub=$(openssl pkey -in "$key" -passin pass: -pubout) || return 1
    [ "$certpub" = "$keypub" ]
}

stage_transport() {
    # Never touch existing certificate material before preflight. WORK_DIR
    # is private and removed by the installer trap.
    [ "$CFG_TRANSPORT_VERSION" = 1 ] || return 0
    [ "$CFG_PROTOCOL" = https ] || return 0
    local cert="$CFG_SECRETS_DIR/tls/server.crt" key="$CFG_SECRETS_DIR/tls/server.key"
    local fqdn short host san name
    if [ -n "$TLS_CERT_OPT" ]; then
        validate_tls_pair "$TLS_CERT_OPT" "$TLS_KEY_OPT" || { echo "Invalid custom TLS certificate/key" >&2; return 1; }
        mkdir -p "$WORK_DIR/tls" || return 1
        install -m 600 "$TLS_CERT_OPT" "$WORK_DIR/tls/server.crt" || return 1
        install -m 600 "$TLS_KEY_OPT" "$WORK_DIR/tls/server.key" || return 1
    elif [ -e "$cert" ] || [ -e "$key" ]; then
        validate_tls_pair "$cert" "$key" || { echo "Invalid existing certificate/key; supply a valid custom pair" >&2; return 1; }
        if [ -n "$TLS_HOST_OPT" ] && ! openssl x509 -in "$cert" -noout -checkhost "$TLS_HOST_OPT" | grep -q 'does match'; then
            echo "Existing certificate does not match --tls-hostname; supply a replacement certificate/key" >&2; return 1
        fi
    else
        fqdn="$(hostname -f 2>/dev/null || hostname)"
        short="$(hostname -s 2>/dev/null || hostname)"
        host="${TLS_HOST_OPT:-$fqdn}"
        [[ "$host" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || host=localhost
        san='DNS:localhost,IP:127.0.0.1,IP:::1'
        for name in "$fqdn" "$short" "$host"; do
            if [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then san="$san,DNS:$name"; fi
        done
        case "$CFG_BIND" in
            0.0.0.0|::|127.0.0.1|"") ;;
            *) if [[ "$CFG_BIND" =~ ^[0-9a-fA-F:.]+$ ]]; then san="$san,IP:$CFG_BIND"; fi ;;
        esac
        mkdir -p "$WORK_DIR/tls" || return 1
        (umask 077; openssl req -x509 -nodes -newkey rsa:2048 -sha256 -days 365 \
            -keyout "$WORK_DIR/tls/server.key" -out "$WORK_DIR/tls/server.crt" \
            -subj "/CN=$host" -addext "subjectAltName=$san" >/dev/null 2>&1) || return 1
        validate_tls_pair "$WORK_DIR/tls/server.crt" "$WORK_DIR/tls/server.key" || return 1
    fi
    return 0
}

write_transport() {
    [ "$CFG_TRANSPORT_VERSION" = 1 ] || return 0
    mkdir -p "$CFG_SECRETS_DIR" || return 1
    local f staged
    if [ -d "$WORK_DIR/tls" ]; then
        mkdir -p "$CFG_SECRETS_DIR/tls" || return 1
        chmod 700 "$CFG_SECRETS_DIR/tls" || return 1
        for f in server.crt server.key; do
            staged=$(mktemp "$CFG_SECRETS_DIR/tls/.transport.XXXXXX") || return 1
            install -m 600 "$WORK_DIR/tls/$f" "$staged" || return 1
            mv -f "$staged" "$CFG_SECRETS_DIR/tls/$f" || return 1
        done
    fi
    staged=$(mktemp "$CFG_SECRETS_DIR/.protocol.XXXXXX") || return 1
    printf '%s\n' "$CFG_PROTOCOL" > "$staged" || return 1
    chmod 600 "$staged" || return 1
    mv -f "$staged" "$CFG_SECRETS_DIR/gateway-protocol"
}

set_env_protocol() {
    local staged
    staged=$(mktemp "$CFG_DIR/.env.XXXXXX") || return 1
    grep -v '^EFESTOAI_PROTOCOL=' "$CFG_DIR/.env" > "$staged" || true
    printf 'EFESTOAI_PROTOCOL="%s"\n' "$CFG_PROTOCOL" >> "$staged" || return 1
    chmod --reference="$CFG_DIR/.env" "$staged" || return 1
    mv "$staged" "$CFG_DIR/.env" || return 1
    state_set "$(state_file "$CFG_DIR")" protocol "$CFG_PROTOCOL"
}

verify_transport_auth() {
    local host="$CFG_BIND" hdr url code
    case "$host" in 0.0.0.0|::) host=127.0.0.1;; esac
    case "$host" in *:*) host="[$host]";; esac
    url="$CFG_PROTOCOL://$host:$CFG_PORT/v1/models"
    hdr="$(mktemp "$WORK_DIR/auth.XXXXXX")" || return 1
    chmod 600 "$hdr" || return 1
    [ -s "$CFG_SECRETS_DIR/api-key" ] || return 1
    printf 'header = "Authorization: Bearer %s"\n' "$(cat "$CFG_SECRETS_DIR/api-key")" > "$hdr"
    code="$(curl -sSk --max-time 10 -o /dev/null -w '%{http_code}' "$url")" || return 1
    [ "$code" = 401 ] || return 1
    curl -fsSk --max-time 10 -K "$hdr" "$url" | grep -q "$CFG_ALIAS"
}

transport_only() {
    [ -n "$PROTOCOL_OPT" ] || [ -n "$TLS_CERT_OPT$TLS_KEY_OPT$TLS_HOST_OPT" ] || die "--reconfigure requires --http or --https"
    [ -z "$TARGET_VERSION$CONTAINER_OPT$PROJECT_OPT$ALIAS_OPT$PORT_OPT$BIND_OPT$SLOTS_OPT$CAPACITY_OPT$KV_OPT$DRAFT_OPT$MODELS_DIR_OPT$SECRETS_DIR_OPT$GPU_OPT$API_KEY_FILE" ] &&
      [ "$ROTATE_TOKEN$API_KEY_STDIN" = 00 ] || die "--reconfigure changes only transport; use --configure or --update for other settings"
    [ "$DRAFT_SET" = 0 ] || die "--reconfigure does not change draft settings"
    local dir="${DIR_OPT:-$DEF_DIR}" backup
    load_state "$dir" || die "existing install not found at $dir (use --dir)"
    [ -f "$CFG_DIR/.env" ] || die "missing installed .env"
    CFG_TRANSPORT_VERSION="$(state_get gateway_transport_version)"
    [ "$CFG_TRANSPORT_VERSION" = 1 ] ||
      die "installed image does not support gateway reload; first migrate using --update --http or --update --https with a published transport-capable image (one engine restart)"
    resolve_protocol_flags
    if [ "$DRY_RUN" = 1 ]; then
        log "dry-run plan: gateway protocol=$CFG_PROTOCOL (no model or engine changes)"
        return 0
    fi
    acquire_lock
    if [ "$NO_START" = 0 ]; then
        docker exec "$CFG_CONTAINER" test -x /usr/local/bin/gateway-transport ||
          die "running container does not support gateway reload; update to the compatible image first"
    fi
    stage_transport || die "TLS preflight failed; existing configuration unchanged"
    backup="$(backup_config)" || die "could not back up configuration; no changes made"
    if ! write_transport || ! set_env_protocol ||
         { [ "$NO_START" = 0 ] && { ! docker exec "$CFG_CONTAINER" gateway-transport reload || ! verify_transport_auth; }; }; then
        restore_config "$backup"
        if [ "$NO_START" = 0 ]; then
            docker exec "$CFG_CONTAINER" gateway-transport reload || warn "previous gateway reload could not be confirmed; inspect service logs"
        fi
        die "transport reconfiguration failed; previous configuration restored"
    fi
    if [ "$NO_START" = 1 ]; then
        log "transport prepared on disk; apply with docker exec $CFG_CONTAINER gateway-transport reload"
    else
        log "gateway uses $CFG_PROTOCOL (nginx reloaded; engine container not recreated)"
    fi
}

# --- token ----------------------------------------------------------------------------
resolve_token() {
    local key_file="$CFG_SECRETS_DIR/api-key"
    if [ "$ROTATE_TOKEN" = 1 ]; then
        CFG_TOKEN="$(openssl rand -hex 32)"
        CFG_TOKEN_SOURCE="generated"
    elif [ -n "$API_KEY_FILE" ]; then
        [ -r "$API_KEY_FILE" ] || die "--api-key-file $API_KEY_FILE not readable"
        CFG_TOKEN="$(head -1 "$API_KEY_FILE" | tr -d '[:space:]')"
        CFG_TOKEN_SOURCE="file"
    elif [ "$API_KEY_STDIN" = 1 ]; then
        IFS= read -r CFG_TOKEN || CFG_TOKEN=""
        CFG_TOKEN_SOURCE="stdin"
    elif [ -f "$key_file" ]; then
        # Existing install: preserve the key (read from disk, never logged).
        CFG_TOKEN="$(head -1 "$key_file" | tr -d '[:space:]')"
        CFG_TOKEN_SOURCE="preserved"
    elif have_tty && [ "$NONINTERACTIVE" != 1 ]; then
        printf 'API token (Enter = generate a 256-bit key): ' > /dev/tty
        IFS= read -r CFG_TOKEN < /dev/tty || CFG_TOKEN=""
        if [ -n "$CFG_TOKEN" ]; then CFG_TOKEN_SOURCE="tty"; else
            CFG_TOKEN="$(openssl rand -hex 32)"; CFG_TOKEN_SOURCE="generated"
        fi
    else
        CFG_TOKEN="$(openssl rand -hex 32)"
        CFG_TOKEN_SOURCE="generated"
    fi
    [ ${#CFG_TOKEN} -ge 32 ] || die "API token shorter than 32 characters (got ${#CFG_TOKEN})"
    return 0
}

write_api_key() { # atomic tmp+rename, 0600; hot-reloaded by auth.py
    mkdir -p "$CFG_SECRETS_DIR"
    local tmp="$CFG_SECRETS_DIR/.api-key.tmp.$$"
    umask 077
    printf '%s\n' "$CFG_TOKEN" > "$tmp"
    chmod 600 "$tmp"
    mv "$tmp" "$CFG_SECRETS_DIR/api-key"
    umask 022
}

# --- models ----------------------------------------------------------------------------
ensure_models() {
    local name path fsize fsha dest cache marker rev repo sum actual
    name="$(m_model_name)"
    rev="$(m_model_meta revision)"
    repo="$(m_model_meta repo)"
    cache="$CFG_MODELS_DIR/.installer-sha256"
    marker="$CFG_MODELS_DIR/.installer-revision"
    local tmpcache="$cache.tmp.$$"
    mkdir -p "$CFG_MODELS_DIR"
    : > "$tmpcache"

    # Revision marker: a different pinned revision invalidates the whole cache.
    if [ -f "$marker" ] && [ "$(head -1 "$marker")" != "$rev" ]; then
        warn "models revision changed ($(head -1 "$marker") -> $rev) — re-verifying every file"
        : > "$tmpcache"
    fi

    while IFS=$'\t' read -r _model path fsize fsha; do
        dest="$CFG_MODELS_DIR/$path"
        actual="$(stat -c %s "$dest" 2>/dev/null || echo 0)"
        if [ "$DRY_RUN" = 1 ]; then
            if [ "$actual" = "$fsize" ]; then
                log "  [dry-run] $path: present ($fsize bytes) — would verify sha256"
            else
                log "  [dry-run] $path: would download ($fsize bytes) from $HF_BASE/$repo/resolve/$rev/$path"
            fi
            continue
        fi
        mkdir -p "$(dirname "$dest")"
        # Idempotent reuse: size match + the sha cache (path\tsize\tsha) vouch
        # for the file; a cache miss hashes the file (and rewrites the cache).
        if [ "$actual" = "$fsize" ]; then
            local cached
            cached="$(grep -P "^${path}\t" "$cache" 2>/dev/null | head -1 || true)"
            if [ -n "$cached" ] && [ "$cached" = "$(printf '%s\t%s\t%s' "$path" "$fsize" "$fsha")" ]; then
                log "  $path: ok (sha256 cache — reuse)"
                printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$tmpcache"
                continue
            fi
            sum="$(sha_of "$dest")"
            if [ "$sum" = "$fsha" ]; then
                log "  $path: ok (sha256 verified — reuse)"
                printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$tmpcache"
                continue
            fi
            warn "$path: sha256 mismatch (got ${sum:0:12}…, expected ${fsha:0:12}…) — re-downloading"
            rm -f "$dest"
        elif [ "$actual" -gt "$fsize" ] 2>/dev/null; then
            warn "$path: unexpected size $actual > $fsize — re-downloading"
            rm -f "$dest"
        else
            log "  resuming $path ($actual/$fsize bytes)"
        fi
        step "  downloading $path ($fsize bytes)"
        # Plain curl with resume (no HF CLI, no git-lfs): the resolve URL
        # follows the LFS pointer to the CDN.
        curl -fL --retry 3 -C - -o "$dest" "$HF_BASE/$repo/resolve/$rev/$path" || {
            rm -f "$dest"
            die "download failed for $path (partial removed; re-run to resume)"
        }
        sum="$(sha_of "$dest")"
        [ "$sum" = "$fsha" ] || { rm -f "$dest"; die "$path: sha256 mismatch after download (got $sum, expected $fsha)"; }
        printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$tmpcache"
    done < <(m_files)
    if [ "$DRY_RUN" = 1 ]; then
        rm -f "$tmpcache"
        log "models: plan ok (release $CFG_RELEASE, revision ${rev:0:12})"
        return 0
    fi
    mv "$tmpcache" "$cache"
    printf '%s\n' "$rev" > "$marker"

    # H8 format check: the checkpoint magic is PRCH8F01 (first 8 bytes).
    local ckpt="$CFG_MODELS_DIR/qwen.h8"
    if [ -f "$ckpt" ]; then
        [ "$(head -c 8 "$ckpt")" = "PRCH8F01" ] ||
            die "$ckpt is not an H8 checkpoint (magic '$(head -c 8 "$ckpt")' != PRCH8F01)"
        log "checkpoint: H8 format ok (PRCH8F01)"
    fi
    [ -s "$CFG_MODELS_DIR/tokenizer/tiktoken.model" ] && [ -s "$CFG_MODELS_DIR/tokenizer/tokenizer_config.json" ] ||
        die "tokenizer incomplete in $CFG_MODELS_DIR/tokenizer"
    log "models: ok (revision ${rev:0:12}, all files verified)"
    return 0
}

# --- image ------------------------------------------------------------------------------
ensure_image_meta() {
    CFG_IMAGE_REPO="$(m_rel_field image_repo)"
    CFG_IMAGE_DIGEST="$(m_rel_field image_digest)"
    CFG_IMAGE="$CFG_IMAGE_REPO@$CFG_IMAGE_DIGEST"
}

ensure_image() {
    ensure_image_meta
    if [ "$DRY_RUN" = 1 ]; then
        log "  [dry-run] would ensure image $CFG_IMAGE (docker pull by digest)"
        return 0
    fi
    if docker image inspect "$CFG_IMAGE" >/dev/null 2>&1; then
        log "image $CFG_IMAGE: present locally"
        return 0
    fi
    step "pulling image $CFG_IMAGE"
    docker pull "$CFG_IMAGE" >/dev/null ||
        die "docker pull $CFG_IMAGE failed (registry reachable? linux/amd64 host?)"
    return 0
}

# --- install files ------------------------------------------------------------------------
write_install_files() {
    mkdir -p "$CFG_DIR" "$CFG_MODELS_DIR" "$CFG_SECRETS_DIR"
    # Compose (release artifact, fetched/verified in fetch_manifest).
    cp "$COMPOSE_SRC" "$CFG_DIR/docker-compose.yml"
    # Manifest snapshot (pins of this install).
    cp "$MANIFEST_FILE" "$CFG_DIR/install-manifest.json"
    # .env — generated configuration (no secrets; the token lives in
    # secrets/api-key). Values quoted so paths with spaces survive.
    local env="$CFG_DIR/.env" previous="$WORK_DIR/previous.env"
    [ ! -f "$env" ] || cp -p "$env" "$previous"
    cat > "$env" <<EOF
# Generated by install.sh ($SCRIPT_VERSION) — efestoai-h100-qwen4 $CFG_RELEASE
# Deployment vars (read by docker-compose.yml interpolation).
EFESTOAI_PROJECT_NAME="$CFG_PROJECT"
EFESTOAI_CONTAINER_NAME="$CFG_CONTAINER"
EFESTOAI_IMAGE="$CFG_IMAGE"
EFESTOAI_BIND="$CFG_BIND"
EFESTOAI_PORT="$CFG_PORT"
EFESTOAI_PROTOCOL="$CFG_PROTOCOL"
EFESTOAI_MODELS_DIR="$CFG_MODELS_DIR"
EFESTOAI_SECRETS_DIR="$CFG_SECRETS_DIR"
EFESTOAI_RESTART_POLICY="$DEF_RESTART"
EFESTOAI_UID="$CFG_UID"
EFESTOAI_GID="$CFG_GID"
EFESTOAI_MODEL_ALIAS="$CFG_ALIAS"
EFESTOAI_NODE_ID="$CFG_NODE_ID"
EFESTOAI_HEALTH_INTERVAL="$DEF_HEALTH_INTERVAL"
EFESTOAI_HEALTH_TIMEOUT="$DEF_HEALTH_TIMEOUT"
EFESTOAI_HEALTH_RETRIES="$DEF_HEALTH_RETRIES"
EFESTOAI_HEALTH_START_PERIOD="$DEF_HEALTH_START_PERIOD"
# Container runtime (NVIDIA).
TOKEN_FILE=/run/secrets/api-key
NVIDIA_VISIBLE_DEVICES="$CFG_GPU"
NVIDIA_DRIVER_CAPABILITIES="compute,utility"
# Engine vars (read by the container entrypoint).
PERENCE_PORT=18000
PERENCE_SLOTS="$CFG_SLOTS"
PERENCE_CAPACITY="$CFG_CAPACITY"
PERENCE_KV_DTYPE="$CFG_KV_DTYPE"
PERENCE_DRAFT="$CFG_DRAFT"
# Escape hatch for unmapped engine flags (word-split, last wins); empty by
# default — add flags here manually if needed (regenerated on reinstall).
PERENCE_EXTRA_ARGS=""
EOF
    if [ -f "$previous" ]; then
        local line name
        while IFS= read -r line || [ -n "$line" ]; do
            [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || continue
            name="${line%%=*}"
            case "$name" in
                PERENCE_EXTRA_ARGS|EFESTOAI_HEALTH_INTERVAL|EFESTOAI_HEALTH_TIMEOUT|EFESTOAI_HEALTH_RETRIES|EFESTOAI_HEALTH_START_PERIOD|EFESTOAI_RESTART_POLICY|NVIDIA_DRIVER_CAPABILITIES)
                    # Replace generated defaults with the previous exact line.
                    awk -v n="$name" '$0 !~ ("^" n "=")' "$env" > "$WORK_DIR/env.merge"
                    printf '%s\n' "$line" >> "$WORK_DIR/env.merge"
                    cat "$WORK_DIR/env.merge" > "$env" ;;
                EFESTOAI_IMAGE|EFESTOAI_PROTOCOL|TOKEN_FILE) ;;
                *) grep -q "^$name=" "$env" || printf '%s\n' "$line" >> "$env" ;;
            esac
        done < "$previous"
    fi
    chmod 600 "$env"
    # State (machine-readable install record; NO secrets).
    local f; f="$(state_file "$CFG_DIR")"
    touch "$f"
    state_set "$f" schema "efestoai-h100-qwen4-install-state/1"
    state_set "$f" release "$CFG_RELEASE"
    state_set "$f" image "$CFG_IMAGE"
    state_set "$f" container_name "$CFG_CONTAINER"
    state_set "$f" project_name "$CFG_PROJECT"
    state_set "$f" alias "$CFG_ALIAS"
    state_set "$f" port "$CFG_PORT"
    state_set "$f" bind "$CFG_BIND"
    state_set "$f" protocol "$CFG_PROTOCOL"
    state_set "$f" gateway_transport_version "${CFG_TRANSPORT_VERSION:-0}"
    state_set "$f" slots "$CFG_SLOTS"
    state_set "$f" capacity "$CFG_CAPACITY"
    state_set "$f" kv_dtype "$CFG_KV_DTYPE"
    state_set "$f" draft "$CFG_DRAFT"
    state_set "$f" models_dir "$CFG_MODELS_DIR"
    state_set "$f" secrets_dir "$CFG_SECRETS_DIR"
    state_set "$f" gpu "$CFG_GPU"
    state_set "$f" node_id "$CFG_NODE_ID"
    state_set "$f" uid "$CFG_UID"
    state_set "$f" gid "$CFG_GID"
    state_set "$f" token_source "$CFG_TOKEN_SOURCE"
    state_set "$f" installer_version "$SCRIPT_VERSION"
    state_set "$f" installed_at "$(date -u +%FT%TZ)"
    if [ -n "$(state_get updated_at)" ]; then
        state_set "$f" updated_at "$(date -u +%FT%TZ)"
    fi
    log "install files: docker-compose.yml + .env + install-manifest.json + .installer-state"
    return 0
}

# --- service start / health / smoke ------------------------------------------------------------
dur_secs() {
    local v="$1" n u
    n="${v%[smh]}"; u="${v: -1}"
    case "$u" in
        s) printf '%s' "$(( ${n:-0} ))" ;;
        m) printf '%s' "$(( ${n:-0} * 60 ))" ;;
        h) printf '%s' "$(( ${n:-0} * 3600 ))" ;;
        *) printf '%s' "${v:-0}" ;;
    esac
}

compose_up() {
    step "starting service (docker compose up -d in $CFG_DIR)"
    (cd "$CFG_DIR" && docker compose up -d) || { warn "docker compose up -d failed (see output above)"; return 1; }
    return 0
}

wait_healthy() {
    local wait_s="${EFESTOAI_HEALTH_WAIT:-}" iv to rt sp st deadline
    if [ -z "$wait_s" ]; then
        iv="$(dur_secs "$DEF_HEALTH_INTERVAL")"
        to="$(dur_secs "$DEF_HEALTH_TIMEOUT")"
        rt="$DEF_HEALTH_RETRIES"
        sp="$(dur_secs "$DEF_HEALTH_START_PERIOD")"
        wait_s=$(( ${sp:-900} + ${rt:-5} * ${iv:-60} + ${to:-10} + 240 ))
    fi
    step "waiting for health (up to ${wait_s}s; the cold model load is covered by start_period)"
    st=""
    deadline=$((SECONDS + wait_s))
    while [ "$SECONDS" -lt "$deadline" ]; do
        st="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$CFG_CONTAINER" 2>/dev/null || echo missing)"
        case "$st" in
            healthy) log "health: healthy"; return 0 ;;
            unhealthy|exited|dead|missing|unknown)
                warn "container state '$st' during health wait — check: (cd $CFG_DIR && docker compose logs --tail=50)"; return 1 ;;
        esac
        sleep 5
    done
    warn "health wait timed out after ${wait_s}s (last state '${st:-?}')"
    return 1
}

# smoke — through the GATEWAY (HTTPS, self-signed -> -k). The engine serves
# /v1/models + /v1/chat/completions (OpenAI-compatible, streaming + tool
# calling + images + thinking); /v1/messages (Anthropic) is NOT implemented
# by the engine and is deliberately not probed.
smoke() {
    if [ "$DRY_RUN" = 1 ]; then return 0; fi
    local host="$CFG_BIND" hdr body ok=1 url
    case "$host" in
        0.0.0.0|"::") host="127.0.0.1" ;;
    esac
    hdr="$(mktemp)"; chmod 600 "$hdr"
    printf 'header = "Authorization: Bearer %s"\n' "$CFG_TOKEN" > "$hdr"
    url="$CFG_PROTOCOL://$host:$CFG_PORT"
    if curl -fsSk "$url/health" >/dev/null 2>&1; then
        log "smoke: /health ok"
    else
        ok=0; warn "smoke: /health failed"
    fi
    if curl -fsSk -K "$hdr" "$url/v1/models" 2>/dev/null | grep -q "$CFG_ALIAS"; then
        log "smoke: /v1/models serves '$CFG_ALIAS'"
    else
        ok=0; warn "smoke: /v1/models did not list '$CFG_ALIAS'"
    fi
    body="$(mktemp)"
    printf '{"model":"%s","messages":[{"role":"user","content":"Reply with OK"}],"max_tokens":8}' "$CFG_ALIAS" > "$body"
    if curl -fsSk -K "$hdr" -H 'Content-Type: application/json' --data-binary "@$body" \
        "$url/v1/chat/completions" 2>/dev/null | grep -q 'choices'; then
        log "smoke: OpenAI /v1/chat/completions ok"
    else
        ok=0; warn "smoke: OpenAI chat completions failed"
    fi
    printf '{"model":"%s","messages":[{"role":"user","content":"Count to 3"}],"max_tokens":16,"stream":true}' "$CFG_ALIAS" > "$body"
    if curl -fsSk -K "$hdr" -H 'Content-Type: application/json' --data-binary "@$body" \
        "$url/v1/chat/completions" 2>/dev/null | grep -q 'data:'; then
        log "smoke: streaming ok"
    else
        ok=0; warn "smoke: streaming failed"
    fi
    rm -f "$hdr" "$body"
    [ "$ok" = 1 ] || { warn "smoke failed (inspect logs)"; return 1; }
    return 0
}

summary() {
    local host="$CFG_BIND"
    case "$host" in
        0.0.0.0|"::") host="127.0.0.1" ;;
    esac
    log ""
    log "================ installation summary ================"
    log "product:        efestoai-h100-qwen4 $CFG_RELEASE (installer $SCRIPT_VERSION)"
    log "image:          $CFG_IMAGE"
    log "checkpoint:     $(m_model_meta repo) @ $(m_model_meta revision | cut -c1-12)"
    log "install dir:    $CFG_DIR"
    log "models:         $CFG_MODELS_DIR (qwen.h8 + tokenizer/)"
    log "container:      $CFG_CONTAINER (project $CFG_PROJECT)"
    log "served name:    $CFG_ALIAS"
    log "gateway:        $CFG_PROTOCOL://$host:$CFG_PORT/  (API + web console)"
    log "web console:    $CFG_PROTOCOL://$host:$CFG_PORT/ui/  (login with the API token)"
    log "API key:        $CFG_SECRETS_DIR/api-key (0600, source: $CFG_TOKEN_SOURCE)"
    log ""
    log "try it:"
    log "  TOKEN=\$(cat $CFG_SECRETS_DIR/api-key)"
    log "  curl -k -H \"Authorization: Bearer \$TOKEN\" \\"
    log "    $CFG_PROTOCOL://$host:$CFG_PORT/v1/chat/completions \\"
    log "    -H 'Content-Type: application/json' \\"
    log "    -d '{\"model\":\"$CFG_ALIAS\",\"messages\":[{\"role\":\"user\",\"content\":\"Hello\"}]}'"
    log ""
    log "ops:  (cd $CFG_DIR && docker compose logs -f | ps | down | restart)"
    log "      $CFG_CONTAINER --rotate-token: re-run install.sh --rotate-token"
    if [ "$WARN_COUNT" -gt 0 ]; then
        log ""
        log "completed with $WARN_COUNT warning(s)."
    fi
    log "====================================================="
    return 0
}

# --- check mode -----------------------------------------------------------------------------
status_report() {
    step "status"
    local st
    st="$(docker inspect -f '{{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CFG_CONTAINER" 2>/dev/null || echo 'not installed')"
    log "  container:  $CFG_CONTAINER — $st"
    ensure_image_meta
    if docker image inspect "$CFG_IMAGE" >/dev/null 2>&1; then
        log "  image:      $CFG_IMAGE — present"
    else
        log "  image:      $CFG_IMAGE — NOT local (would pull)"
    fi
    local n=0 bad=0
    while IFS=$'\t' read -r _model path fsize fsha; do
        n=$((n + 1))
        local dest="$CFG_MODELS_DIR/$path"
        if [ "$(stat -c %s "$dest" 2>/dev/null || echo 0)" = "$fsize" ]; then
            bad=$((bad + 1))
        fi
    done < <(m_files)
    log "  models:     $bad/$n files at the pinned size in $CFG_MODELS_DIR"
    if [ -f "$CFG_SECRETS_DIR/api-key" ]; then
        log "  api-key:    present ($(wc -c < "$CFG_SECRETS_DIR/api-key" | tr -d ' ') bytes, 0600 expected)"
    else
        log "  api-key:    ABSENT"
    fi
    log "  state:      release=$(state_get release) slots=$(state_get slots) capacity=$(state_get capacity) kv=$(state_get kv_dtype) draft=$(state_get draft) port=$(state_get port) bind=$(state_get bind) protocol=$CFG_PROTOCOL"
    return 0
}

# --- lock -----------------------------------------------------------------------------------
acquire_lock() {
    local base="$CFG_DIR"
    mkdir -p "$base" 2>/dev/null || true
    LOCK_DIR="$base/.installer.lock.d"
    local i=0 holder
    while ! mkdir "$LOCK_DIR" 2>/dev/null; do
        # Stale-lock takeover: the holder writes its PID; a recorded dead
        # PID means the previous run was killed without running its EXIT trap.
        holder="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
        if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
            rm -f "$LOCK_DIR/pid" 2>/dev/null || true
            rmdir "$LOCK_DIR" 2>/dev/null || true
            continue
        fi
        i=$((i + 1))
        [ "$i" -le 60 ] || die "another installer (pid $holder) holds the lock ($LOCK_DIR)"
        sleep 2
    done
    printf '%s\n' "$$" > "$LOCK_DIR/pid"
    return 0
}

release_lock() {
    if [ -n "$LOCK_DIR" ] && [ "$(cat "$LOCK_DIR/pid" 2>/dev/null || true)" = "$$" ]; then
        rm -f "$LOCK_DIR/pid"
        rmdir "$LOCK_DIR" 2>/dev/null || true
    fi
}

# --- update transaction ------------------------------------------------------------------------
backup_config() {
    local backup f
    backup="$(mktemp -d "$CFG_DIR/.installer-backup.XXXXXX")" || return 1
    chmod 700 "$backup" || return 1
    for f in .env docker-compose.yml install-manifest.json .installer-state; do
        [ ! -e "$CFG_DIR/$f" ] || cp -p "$CFG_DIR/$f" "$backup/$f" || return 1
    done
    mkdir -m 700 "$backup/secrets" || return 1
    for f in api-key gateway-protocol tls/server.crt tls/server.key; do
        if [ -e "$CFG_SECRETS_DIR/$f" ]; then
            mkdir -p "$(dirname "$backup/secrets/$f")" || return 1
            install -m 600 "$CFG_SECRETS_DIR/$f" "$backup/secrets/$f" || return 1
        fi
    done
    printf '%s\n' "$backup"
}

restore_config() {
    local backup="$1" f
    for f in .env docker-compose.yml install-manifest.json .installer-state; do
        if [ -e "$backup/$f" ]; then cp -p "$backup/$f" "$CFG_DIR/$f"; else rm -f "$CFG_DIR/$f"; fi
    done
    for f in api-key gateway-protocol tls/server.crt tls/server.key; do
        if [ -e "$backup/secrets/$f" ]; then
            mkdir -p "$(dirname "$CFG_SECRETS_DIR/$f")"
            install -m 600 "$backup/secrets/$f" "$CFG_SECRETS_DIR/$f"
        else
            rm -f "$CFG_SECRETS_DIR/$f"
        fi
    done
    log "restored previous config from $backup"
}

# --- main -----------------------------------------------------------------------------------------
main() {
    parse_args "$@"
    if [ "$MODE" = configure ] && [ -n "$PROTOCOL_OPT$TLS_CERT_OPT$TLS_KEY_OPT$TLS_HOST_OPT" ]; then MODE=transport; fi
    if [ "$MODE" = transport ]; then
        WORK_DIR="$(mktemp -d)"
        trap 'rm -rf "$WORK_DIR" 2>/dev/null || true; release_lock' EXIT
        transport_only
        return
    fi

    local mutating=0
    case "$MODE" in
        install|update|configure) mutating=1 ;;
    esac
    if [ "$DRY_RUN" = 1 ] && [ "$mutating" = 0 ]; then
        die "--dry-run applies to install/update/configure (use --check for a status report)"
    fi

    fetch_manifest
    # Single EXIT trap (set once, fires on every exit path incl. die):
    # work dir + installer lock. Single-quoted so the variables expand at
    # trap-fire time, not here.
    trap 'rm -rf "$WORK_DIR" 2>/dev/null || true; release_lock' EXIT
    resolve_config
    if [ "$MODE" = "check" ]; then
        preflight
        status_report
        return 0
    fi

    # --update: same version => no-op.
    if [ "$MODE" = "update" ]; then
        local cur; cur="$(state_get release)"
        if [ -n "$cur" ] && [ "$cur" = "$CFG_RELEASE" ] && [ -z "$PROTOCOL_OPT" ] && [ "$NO_START" = 0 ]; then
            log "already at release $CFG_RELEASE — no-op (use --version to move)"
            return 0
        fi
    fi

    acquire_lock

    if [ "$DRY_RUN" = 1 ]; then
        step "dry-run plan ($MODE)"
        ensure_image_meta
        log "  release:        $CFG_RELEASE"
        log "  protocol:       $CFG_PROTOCOL"
        log "  image:          would ensure $CFG_IMAGE (pull by digest)"
        ensure_models
        log "  files:          would write $CFG_DIR/{docker-compose.yml,.env,install-manifest.json,.installer-state}"
        local token_plan="generated (openssl rand -hex 32), shown once"
        if [ "$ROTATE_TOKEN" = 1 ]; then
            token_plan="rotated (fresh 256-bit key)"
        elif [ -n "$API_KEY_FILE" ]; then
            token_plan="from --api-key-file"
        elif [ "$API_KEY_STDIN" = 1 ]; then
            token_plan="from stdin"
        elif [ -f "$CFG_SECRETS_DIR/api-key" ]; then
            token_plan="preserved (existing secrets/api-key)"
        fi
        log "  token:          $token_plan"
        if [ "$NO_START" = 0 ]; then
            log "  service:        would docker compose up -d + wait healthy + smoke"
        else
            log "  service:        --no-start (prepare only)"
        fi
        return 0
    fi

    preflight
    stage_transport || die "TLS preflight failed; no changes made"
    resolve_token

    local backup=""
    if [ "$MODE" = "update" ] || [ "$MODE" = "configure" ]; then
        backup="$(backup_config)" || die "could not back up configuration; no changes made"
    fi

    ensure_models
    ensure_image
    [ "$CFG_TOKEN_SOURCE" = preserved ] || write_api_key
    if ! write_transport; then
        [ -z "$backup" ] || restore_config "$backup"
        die "failed to write transport configuration"
    fi
    write_install_files

    if [ "$NO_START" = 1 ]; then
        log "--no-start: config prepared on disk; apply with (cd $CFG_DIR && docker compose up -d)"
        summary
        return 0
    fi

    if ! compose_up || ! wait_healthy || ! smoke; then
        if [ -n "$backup" ]; then
            warn "new configuration failed — rolling back"
            restore_config "$backup"
            compose_up && wait_healthy || warn "rollback service health could not be confirmed"
        fi
        die "installation/reconfiguration failed"
    fi

    # One-time key display (generated keys only, tty only).
    if [ "$CFG_TOKEN_SOURCE" = "generated" ] && have_tty; then
        printf '\nAPI token (shown ONCE — also in %s/api-key):\n  %s\n\n' "$CFG_SECRETS_DIR" "$CFG_TOKEN" > /dev/tty
    fi

    summary
    return 0
}

# Run main when executed as a file or from stdin (curl | bash).
# Bash leaves BASH_SOURCE empty on stdin; use a nounset-safe expansion.
# Sourcing the file (e.g. by tests) must still only define functions.
if [ -z "${BASH_SOURCE[0]:-}" ] || [ "${BASH_SOURCE[0]:-}" = "$0" ]; then
    main "$@"
fi