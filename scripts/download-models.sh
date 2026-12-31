#!/usr/bin/env bash
# download-models.sh — fetch/verify the H8 checkpoint + tokenizer for a repo
# checkout (the installer embeds the same logic). Pins come from
# install-manifest.json (repo root): HF repo, revision, per-file size+sha256.
#
# Usage:
#   ./scripts/download-models.sh [--check] [--models-dir DIR] [--hf-base URL]
#
#   --check       verify only (size + sha256 via the cache; no download)
#   --models-dir  models directory (default <repo>/models)
#   --hf-base     HF base URL (default https://huggingface.co)
#
# Plain curl with resume (no git-lfs, no HF CLI): the resolve URL follows the
# LFS pointer to the CDN. Idempotent: a sha cache (models/.download-sha256)
# + a revision marker (models/.download-revision) make re-runs cheap; a
# corrupted file (sha mismatch) is re-downloaded.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS_DIR="$ROOT/models"
HF_BASE="https://huggingface.co"
CHECK_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --check) CHECK_ONLY=1 ;;
        --models-dir) MODELS_DIR="$2"; shift ;;
        --hf-base) HF_BASE="$2"; shift ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
        *) printf 'ERROR: unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
    shift
done

MANIFEST="$ROOT/install-manifest.json"
[ -f "$MANIFEST" ] || { printf 'ERROR: %s not found\n' "$MANIFEST" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1 \
    || { printf 'ERROR: jq or python3 required to read the manifest\n' >&2; exit 1; }

sha_of() { sha256sum "$1" | awk '{print $1}'; }

# --- pins from the manifest (stable release) ---------------------------------
if command -v jq >/dev/null 2>&1; then
    RELEASE="$(jq -r '.stable' "$MANIFEST")"
    MODEL="$(jq -r ".releases[\"$RELEASE\"].models | keys[0]" "$MANIFEST")"
    REPO="$(jq -r ".releases[\"$RELEASE\"].models[\"$MODEL\"].repo" "$MANIFEST")"
    REV="$(jq -r ".releases[\"$RELEASE\"].models[\"$MODEL\"].revision" "$MANIFEST")"
    FILES="$(jq -r ".releases[\"$RELEASE\"].models[\"$MODEL\"].files | to_entries[] | \"\(.key)\t\(.value.size)\t\(.value.sha256)\"" "$MANIFEST")"
else
    RELEASE="$(python3 -I -c "import json,sys; print(json.load(open(sys.argv[1]))['stable'])" "$MANIFEST")"
    read -r MODEL REPO REV < <(python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1]))
rel=d['releases'][d['stable']]
name,m=next(iter(rel['models'].items()))
print(name, m['repo'], m['revision'])
" "$MANIFEST")
    FILES="$(python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1]))
rel=d['releases'][d['stable']]
for name,m in rel['models'].items():
    for path,f in m['files'].items():
        print(f\"{path}\t{f['size']}\t{f['sha256']}\")
" "$MANIFEST")"
fi
[ -n "$REV" ] && [ "$REV" != "None" ] || { printf 'ERROR: no revision in the manifest\n' >&2; exit 1; }

printf '==> %s @ %s (release %s)\n' "$REPO" "${REV:0:12}" "$RELEASE"
printf '    models dir: %s\n' "$MODELS_DIR"

CACHE="$MODELS_DIR/.download-sha256"
MARKER="$MODELS_DIR/.download-revision"
TMP="$CACHE.tmp.$$"
mkdir -p "$MODELS_DIR"
: > "$TMP"

if [ -f "$MARKER" ] && [ "$(head -1 "$MARKER")" != "$REV" ]; then
    printf 'WARNING: revision changed (%s -> %s) — re-verifying every file\n' \
        "$(head -1 "$MARKER")" "${REV:0:12}" >&2
fi

failures=0
while IFS=$'\t' read -r path fsize fsha; do
    dest="$MODELS_DIR/$path"
    actual="$(stat -c %s "$dest" 2>/dev/null || echo 0)"
    if [ "$actual" = "$fsize" ]; then
        cached="$(grep -F "${path}	" "$CACHE" 2>/dev/null | head -1 || true)"
        if [ -n "$cached" ] && [ "$cached" = "$(printf '%s\t%s\t%s' "$path" "$fsize" "$fsha")" ]; then
            printf '  %-38s ok (cache — reuse)\n' "$path"
            printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$TMP"
            continue
        fi
        sum="$(sha_of "$dest")"
        if [ "$sum" = "$fsha" ]; then
            printf '  %-38s ok (sha256 verified — reuse)\n' "$path"
            printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$TMP"
            continue
        fi
        printf '  %-38s sha256 MISMATCH (%s…)\n' "$path" "${sum:0:12}"
        failures=$((failures + 1))
        [ "$CHECK_ONLY" = 1 ] && continue
        rm -f "$dest"
    else
        printf '  %-38s %s/%s bytes\n' "$path" "$actual" "$fsize"
        failures=$((failures + 1))
        [ "$CHECK_ONLY" = 1 ] && continue
    fi
    mkdir -p "$(dirname "$dest")"
    printf '==> downloading %s\n' "$path"
    curl -fL --retry 3 -C - -o "$dest" "$HF_BASE/$REPO/resolve/$REV/$path" || {
        rm -f "$dest"
        printf 'ERROR: download failed for %s (partial removed; re-run to resume)\n' "$path" >&2
        exit 1
    }
    sum="$(sha_of "$dest")"
    [ "$sum" = "$fsha" ] || { rm -f "$dest"; printf 'ERROR: %s sha256 mismatch after download\n' "$path" >&2; exit 1; }
    printf '%s\t%s\t%s\n' "$path" "$fsize" "$fsha" >> "$TMP"
done <<< "$FILES"
mv "$TMP" "$CACHE"
printf '%s\n' "$REV" > "$MARKER"

# H8 format check (magic PRCH8F01).
if [ -s "$MODELS_DIR/qwen.h8" ]; then
    magic="$(head -c 8 "$MODELS_DIR/qwen.h8")"
    [ "$magic" = "PRCH8F01" ] || { printf 'ERROR: qwen.h8 magic %s != PRCH8F01\n' "$magic" >&2; exit 1; }
fi

if [ "$CHECK_ONLY" = 1 ]; then
    [ "$failures" -eq 0 ] || { printf 'ERROR: %s file(s) missing or corrupted\n' "$failures" >&2; exit 1; }
    printf '==> check ok (all files present and verified)\n'
else
    printf '==> done (all files verified)\n'
fi