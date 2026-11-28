#!/usr/bin/env bash
# Copy a live stack's config into this repo, leaving key material behind.
# Run by hand, before any sanitizing.
#
#   scripts/import-stack.sh wazuh ~/docker/wazuh/wazuh-docker/single-node
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: $0 <stack-name> <live-source-dir>" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STACK="$1"
SRC="${2%/}"
DEST="$ROOT/$STACK"

[ -d "$SRC" ] || { echo "source not found: $SRC" >&2; exit 1; }
command -v rsync >/dev/null || { echo "rsync is required" >&2; exit 1; }

mkdir -p "$DEST"
rsync -a --no-owner --no-group \
  --exclude='.git/' \
  --exclude='.env' --exclude='*.env' \
  --exclude='*.pem' --exclude='*.key' --exclude='*.crt' \
  --exclude='*.p12' --exclude='*.pfx' --exclude='*.jks' \
  --exclude='*_ssl_certs/' \
  --exclude='*.log' --exclude='*.bak' --exclude='*.swp' \
  "$SRC"/ "$DEST"/

echo
echo "Imported $SRC -> $DEST"
echo "Key and certificate files were left behind. Secrets INSIDE config files are still there."
echo "Do not commit yet. Next: run the sanitizer."
