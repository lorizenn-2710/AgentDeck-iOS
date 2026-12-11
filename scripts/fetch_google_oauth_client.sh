#!/usr/bin/env bash
# Google "installed app" client của gemini-cli là public (Google ghi rõ trong source).
# Không commit secret: tải đúng commit, trích xuất lúc build, truyền qua build setting.
set -euo pipefail

COMMIT="3b93d2adadb078e516eb71c51b97d5150ff05c15"
URL="https://raw.githubusercontent.com/google-gemini/gemini-cli/$COMMIT/packages/core/src/code_assist/oauth2.ts"
MODE="${1:-secret}"

source_text="$(curl -fLsS --retry 3 --connect-timeout 15 --max-time 60 "$URL")"

client_id="$(printf '%s' "$source_text" | tr '\n' ' ' | sed -E "s/.*OAUTH_CLIENT_ID[[:space:]]*=[[:space:]]*'([^']+)'.*/\1/" | head -1)"
client_secret="$(printf '%s' "$source_text" | sed -nE "s/.*OAUTH_CLIENT_SECRET = '([^']+)'.*/\1/p" | head -1)"

if [[ -z "$client_id" || -z "$client_secret" ]]; then
  echo "Không trích xuất được OAuth client công khai từ gemini-cli@$COMMIT" >&2
  exit 1
fi
if [[ ! "$client_id" =~ ^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$ ]]; then
  echo "Client ID không đúng định dạng." >&2
  exit 1
fi
if [[ ! "$client_secret" =~ ^GOCSPX-[A-Za-z0-9_-]{20,}$ ]]; then
  echo "Client secret không đúng định dạng." >&2
  exit 1
fi

case "$MODE" in
  secret) printf '%s\n' "$client_secret" ;;
  id) printf '%s\n' "$client_id" ;;
  env)
    printf 'GOOGLE_OAUTH_CLIENT_ID=%s\n' "$client_id"
    printf 'GOOGLE_OAUTH_CLIENT_SECRET=%s\n' "$client_secret"
    ;;
  *) echo "Dùng: $0 [secret|id|env]" >&2; exit 2 ;;
esac
