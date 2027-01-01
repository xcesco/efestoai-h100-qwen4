#!/usr/bin/env bash
# verify-pins.sh — build/release pin coherence (run before `make build` and
# in CI). Checks:
#   1. upstream/perence submodule gitlink == Dockerfile ARG PERENCE_REF
#      == the revision recorded in install-manifest.json (engine field).
#   2. patches/h100-nvl/*.patch apply cleanly on the submodule (git apply
#      --check, in filename order).
#   3. install.sh MANIFEST_SHA256 == sha256(install-manifest.json).
#   4. install-manifest.json compose_sha256 == sha256(deploy/docker-compose.yml).
#   5. image_digest is a full sha256 (or the documented PIN placeholder —
#      tolerated only with --allow-pending, i.e. pre-push builds).
#   6. Dockerfile base-image ARG digests are full sha256 strings; with
#      --remote, `docker manifest inspect` verifies them against the registry.
# Exit 0 when every pin agrees; 1 on the first mismatch (message on stderr).
# verify-pins.sh [--remote] [--allow-pending]
#
#   --remote         also check the base-image digests against the registry
#   --allow-pending  tolerate the pre-push image_digest placeholder
#                    (PIN-IMAGE-DIGEST): `make build` uses it, because the
#                    remote digest only exists after the Docker Hub push;
#                    the strict gate (`make verify-pins`, release step 3)
#                    does not.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PASS=0; FAIL=0
REMOTE=0; ALLOW_PENDING=0
for arg in "$@"; do
    case "$arg" in
        --remote) REMOTE=1 ;;
        --allow-pending) ALLOW_PENDING=1 ;;
        *) printf 'ERROR: unknown option: %s\n' "$arg" >&2; exit 2 ;;
    esac
done
ok()   { printf '[OK]   %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '[FAIL] %s\n' "$1" >&2; FAIL=$((FAIL+1)); }

# --- 1. submodule <-> Dockerfile <-> manifest --------------------------------
gitlink="$(git ls-tree HEAD upstream/perence 2>/dev/null | awk '{print $3}')"
[ -n "$gitlink" ] || { bad "upstream/perence gitlink not found (submodule initialised?)"; }
perence_ref="$(sed -n 's/^ARG PERENCE_REF=\([0-9a-f]*\).*$/\1/p' Dockerfile | head -1)"
[ -n "$perence_ref" ] || bad "Dockerfile ARG PERENCE_REF not found"
manifest_rev="$(sed -n 's/.*"engine": "Perence \([0-9a-f]*\).*/\1/p' install-manifest.json | head -1)"
[ -n "$manifest_rev" ] || bad "install-manifest.json engine revision not found"
if [ "$gitlink" = "$perence_ref" ] && [ "$perence_ref" = "$manifest_rev" ]; then
    ok "perence pin: gitlink == Dockerfile ARG == manifest (${gitlink:0:12})"
else
    bad "perence pin mismatch: gitlink=$gitlink Dockerfile=$perence_ref manifest=$manifest_rev"
fi

# --- 2. patches apply ---------------------------------------------------------
sub="$ROOT/upstream/perence"
if [ -d "$sub/crates" ]; then
    pfail=0
    for p in "$ROOT"/patches/h100-nvl/*.patch; do
        [ -e "$p" ] || continue
        if git -C "$sub" apply --check "$p" 2>/dev/null; then
            ok "patch applies: $(basename "$p")"
        else
            bad "patch does NOT apply: $(basename "$p")"
            pfail=1
        fi
    done
    [ "$pfail" = 0 ] || bad "patch set incoherent (see above)"
else
    bad "upstream/perence not checked out (git submodule update --init)"
fi

# --- 3/4. checksum pins --------------------------------------------------------
sha_of() { sha256sum "$1" | awk '{print $1}'; }
trim()   { printf '%s' "$1" | tr -d ' \t,'; }
is_sha256() { [[ "$1" =~ ^sha256:[0-9a-f]{64}$ ]]; }

man_sum="$(sha_of install-manifest.json)"
pinned_man="$(trim "$(sed -n 's/^MANIFEST_SHA256="\([^"]*\)"/\1/p' install.sh | head -1)")"
if [ "$pinned_man" = "PIN-MANIFEST-SHA256" ]; then
    bad "install.sh MANIFEST_SHA256 still PIN-MANIFEST-SHA256 (release checklist)"
elif [ "$pinned_man" = "$man_sum" ]; then
    ok "install.sh MANIFEST_SHA256 == install-manifest.json (${man_sum:0:12})"
else
    bad "MANIFEST_SHA256 mismatch: pinned=$pinned_man actual=$man_sum"
fi
compose_sum="$(sha_of deploy/docker-compose.yml)"
pinned_compose="$(trim "$(sed -n 's/"compose_sha256": "\([^"]*\)"/\1/p' install-manifest.json | head -1)")"
if [ "$pinned_compose" = "PIN-COMPOSE-SHA256" ]; then
    bad "manifest compose_sha256 still PIN-COMPOSE-SHA256 (release checklist)"
elif [ "$pinned_compose" = "$compose_sum" ]; then
    ok "manifest compose_sha256 == deploy/docker-compose.yml (${compose_sum:0:12})"
else
    bad "compose_sha256 mismatch: pinned=$pinned_compose actual=$compose_sum"
fi

legacy_sum="$(sha_of deploy/docker-compose.legacy.yml)"
pinned_legacy="$(trim "$(sed -n 's/"legacy_compose_sha256": "\([^"]*\)"/\1/p' install-manifest.json | head -1)")"
[ "$legacy_sum" = "$pinned_legacy" ] && ok "legacy_compose_sha256 pin" || bad "legacy_compose_sha256 mismatch"

# --- 5. image digest ------------------------------------------------------------
digest="$(trim "$(sed -n 's/"image_digest": "\([^"]*\)"/\1/p' install-manifest.json | head -1)")"
case "$digest" in
    sha256:PIN-IMAGE-DIGEST)
        if [ "$ALLOW_PENDING" = 1 ]; then
            ok "manifest image_digest: pre-push placeholder (pin at release; strict gate without --allow-pending)"
        else
            bad "manifest image_digest still PIN-IMAGE-DIGEST (push + pin at release)"
        fi ;;
    *) if is_sha256 "$digest"; then ok "manifest image_digest is a full sha256 (${digest:7:12})"
       else bad "manifest image_digest malformed: $digest"; fi ;;
esac

# --- 6. base-image digests -------------------------------------------------------
for arg in CUDA_DEVEL_DIGEST CUDA_RUNTIME_DIGEST NODE_IMAGE_DIGEST; do
    v="$(trim "$(sed -n "s/^ARG $arg=\(sha256:[0-9a-f]*\).*$/\1/p" Dockerfile | head -1)")"
    if is_sha256 "$v"; then
        ok "Dockerfile ARG $arg is a full sha256 (${v:7:12})"
    else
        bad "Dockerfile ARG $arg malformed: ${v:-<missing>}"
    fi
done
if [ "$REMOTE" = 1 ] && command -v docker >/dev/null 2>&1; then
    for pair in \
        "nvidia/cuda:13.0.2-devel-ubuntu22.04 $(sed -n 's/^ARG CUDA_DEVEL_DIGEST=\(sha256:[0-9a-f]*\).*$/\1/p' Dockerfile | head -1)" \
        "nvidia/cuda:13.0.2-runtime-ubuntu22.04 $(sed -n 's/^ARG CUDA_RUNTIME_DIGEST=\(sha256:[0-9a-f]*\).*$/\1/p' Dockerfile | head -1)" \
        "node:22-bookworm-slim $(sed -n 's/^ARG NODE_IMAGE_DIGEST=\(sha256:[0-9a-f]*\).*$/\1/p' Dockerfile | head -1)"; do
        img="${pair%% *}"; dig="${pair##* }"
        if docker manifest inspect "$img@$dig" >/dev/null 2>&1; then
            ok "registry: $img@$dig resolvable"
        else
            bad "registry: $img@$dig NOT resolvable (digest stale?)"
        fi
    done
fi

echo
printf '=== verify-pins: %d ok, %d fail ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]