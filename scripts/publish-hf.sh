#!/usr/bin/env bash
# publish-hf.sh — publish the EfestoAI H8 checkpoint to Hugging Face from the H100.
#
# The 73.32 GiB checkpoint is never copied to the workstation: the upload runs
# on the H100 over SSH, straight from the checkpoint path. Only the small
# documentation/metadata files are staged (tar over stdin) into a temporary
# directory on the H100.
#
# Credentials (never stored in this repository, never passed as argv):
#   $HF_TOKEN           token value, or
#   $HF_TOKEN_FILE      path to a file containing the token
#                       (default: ~/.config/efestoai/hf-token)
#
# Usage:
#   scripts/publish-hf.sh [REPO_ID]
#
# Environment overrides:
#   HF_HOST       ssh target            (default insiel@h100.insiel.it)
#   HF_MODEL_DIR  checkpoint directory  (default /data-raid0/models/perence/qwen4-35b-a3b)
#   HF_STAGE      remote stage dir      (default /tmp/efestoai-hf-stage)
#   HF_RETRIES    upload retries        (default 3)
set -euo pipefail

REPO="${1:-EfestoAI/Qwen4-35B-A3B-H8-FP8-DFlash2}"
HOST="${HF_HOST:-insiel@h100.insiel.it}"
MODEL_DIR="${HF_MODEL_DIR:-/data-raid0/models/perence/qwen4-35b-a3b}"
STAGE="${HF_STAGE:-/tmp/efestoai-hf-stage}"
RETRIES="${HF_RETRIES:-3}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"

TOKEN="${HF_TOKEN:-}"
TOKEN_FILE="${HF_TOKEN_FILE:-$HOME/.config/efestoai/hf-token}"
if [ -z "$TOKEN" ] && [ -f "$TOKEN_FILE" ]; then
  TOKEN="$(cat "$TOKEN_FILE")"
fi
[ -n "$TOKEN" ] || { echo "publish-hf: set HF_TOKEN or HF_TOKEN_FILE ($TOKEN_FILE)" >&2; exit 2; }

echo "== staging documentation files on $HOST =="
tar -C "$HERE/huggingface" -cf - . |
  ssh "$HOST" "mkdir -p '$STAGE' && tar -xf - -C '$STAGE'"

echo "== staging tokenizer files on $HOST =="
ssh "$HOST" "set -eu
  mkdir -p '$STAGE/tokenizer'
  cp -f '$MODEL_DIR/qwen/tiktoken.model' '$MODEL_DIR/qwen/tokenizer_config.json' '$STAGE/tokenizer/'"

echo "== delivering token via stdin (umask 077) =="
printf '%s\n' "$TOKEN" | ssh "$HOST" 'umask 077; cat > /tmp/.efestoai-hf-token'

echo "== upload on $HOST =="
ssh "$HOST" "set -eu
  export PATH=\"\$HOME/.local/bin:\$PATH\"
  export HF_TOKEN=\"\$(cat /tmp/.efestoai-hf-token)\"
  hf auth whoami
  hf repos create '$REPO' --type model --private --exist-ok
  retry() { n=0; until \"\$@\"; do n=\$((n+1)); [ \"\$n\" -lt '$RETRIES' ] || return 1; sleep 5; done; }
  retry hf upload '$REPO' '$MODEL_DIR/qwen.h8' qwen.h8 --type model \\
    --commit-message 'Upload qwen.h8: 73.32 GiB H8 checkpoint (PRCH8F01)'
  retry hf upload '$REPO' '$STAGE' . --type model \\
    --commit-message 'Add model card, LICENSE, NOTICE, manifest.json, SHA256SUMS, tokenizer'
  rm -f /tmp/.efestoai-hf-token
  rm -rf '$STAGE'
"

echo "== done: https://huggingface.co/$REPO =="
