#!/usr/bin/env bash
# Secret scan for this repo. Exit 0 = clean, 1 = findings.
# Prints file, line number and kind only. Never the matching value.
#
#   scripts/check-secrets.sh            scan the whole repo
#   scripts/check-secrets.sh wazuh      scan one stack folder
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TARGET="${1:-.}"
[ -e "$TARGET" ] || { echo "no such path: $TARGET" >&2; exit 2; }

SELF="scripts/check-secrets.sh"
fail=0

# Files to scan: tracked plus untracked-but-not-ignored, or everything if not a git repo yet.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  mapfile -t FILES < <(git ls-files -co --exclude-standard -- "$TARGET")
else
  mapfile -t FILES < <(find "$TARGET" -type f -not -path './.git/*' | sed 's|^\./||')
fi

report() { echo "FINDING  $1  ->  $2"; fail=1; }

# 1. Files that must never be published.
for f in "${FILES[@]}"; do
  case "$f" in
    *.pem|*.key|*.crt|*.p12|*.pfx|*.jks) report "$f" "key or certificate file" ;;
    .env|*/.env)                         report "$f" "real .env file" ;;
    *id_rsa*|*id_ed25519*)               report "$f" "ssh key file" ;;
    *.bak|*.swp|*.log)                   report "$f" "backup or log file" ;;
  esac
done

# 2. Content patterns. Lines holding a placeholder (CHANGE_ME or ${...}) count as clean.
scan() { # scan <kind> <extended-regex> [<extended-regex of lines to treat as clean>]
  local kind="$1" re="$2" allow="${3:-}" f hits
  for f in "${FILES[@]}"; do
    [ "$f" = "$SELF" ] && continue
    [ -f "$f" ] || continue
    grep -Iq . "$f" 2>/dev/null || continue   # skip binary and empty files
    hits="$(grep -nEi -- "$re" "$f" 2>/dev/null | grep -Ev 'CHANGE_ME|\$\{' \
      | { if [ -n "$allow" ]; then grep -Evi -- "$allow"; else cat; fi; } | cut -d: -f1 | paste -sd, -)"
    [ -n "$hits" ] && report "$f (line $hits)" "$kind"
  done
}

scan "private key block"            '-----BEGIN [A-Z ]*PRIVATE KEY-----'
scan "api key value"                '<api_key>[^<]+</api_key>'
# A <key> holding only an absolute path to a key/cert file (e.g. <indexer><ssl><key>) is a
# file reference, not key material. The file itself is caught by section 1 if it is ever added.
scan "cluster or auth key value"    '<key>[^<]+</key>' '<key>[[:space:]]*/[A-Za-z0-9._/-]+\.(key|pem|crt)[[:space:]]*</key>'
scan "password, secret or token"    '(pass(word|wd)?|secret|token|api[_-]?key)["'"'"']?[[:space:]]*[=:][[:space:]]*["'"'"']?[^[:space:]"'"'"'#]{4,}'
scan "bcrypt password hash"         '\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{20,}'
scan "64-char hex string (API key shape)" '(^|[^a-f0-9])[a-f0-9]{64}([^a-f0-9]|$)'
scan "credentials inside a URL"     '[a-z][a-z0-9+.-]*://[^/[:space:]:@]+:[^/[:space:]@]+@'
scan "webhook URL"                  'hooks\.slack\.com/|discord(app)?\.com/api/webhooks/'

# 3. gitleaks as a second engine when it is installed.
if command -v gitleaks >/dev/null 2>&1; then
  GL_CONF=()
  [ -f "$ROOT/.gitleaks.toml" ] && GL_CONF=(--config "$ROOT/.gitleaks.toml")
  if ! gitleaks dir "$TARGET" "${GL_CONF[@]}" --no-banner --redact >/dev/null 2>&1; then
    if ! gitleaks detect --no-git --source "$TARGET" "${GL_CONF[@]}" --no-banner --redact >/dev/null 2>&1; then
      report "$TARGET" "gitleaks reported leaks (run: gitleaks dir $TARGET ${GL_CONF[*]} --redact)"
    fi
  fi
else
  echo "note: gitleaks not installed, pattern scan only"
fi

if [ "$fail" -eq 0 ]; then
  echo "CLEAN: no findings in $TARGET"
else
  echo
  echo "FAILED: fix the findings above, then re-run."
fi
exit "$fail"
