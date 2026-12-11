#!/usr/bin/env bash
# Tải mã nguồn iSH đúng commit neo vào Vendor/ish-src (không kèm submodule).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DEST="$ROOT/Vendor/ish-src"
COMMIT="35bf43d137364ebbbc155be7d1d7aa980b49333d"
SHA256="c1c034dee0ecd2656e2df6439963f1aa40cf2228b88105d88951246215937b93"
ARCHIVE="$ROOT/Vendor/ish-$COMMIT.tar.gz"

mkdir -p "$ROOT/Vendor"
if [[ ! -f "$ARCHIVE" ]]; then
  echo "Tải iSH $COMMIT"
  curl -fLsS --retry 3 --connect-timeout 20 --max-time 600 \
    "https://codeload.github.com/ish-app/ish/tar.gz/$COMMIT" -o "$ARCHIVE.part"
  mv "$ARCHIVE.part" "$ARCHIVE"
fi

actual="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
if [[ "$actual" != "$SHA256" ]]; then
  echo "SHA-256 sai cho $ARCHIVE: $actual" >&2
  exit 1
fi

if [[ ! -d "$DEST" ]]; then
  mkdir -p "$DEST"
  tar -xzf "$ARCHIVE" --strip-components=1 -C "$DEST"
fi
echo "iSH source: $DEST"
