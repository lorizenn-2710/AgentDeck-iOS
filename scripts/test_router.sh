#!/usr/bin/env bash
# Kiểm tra logic chọn engine của CommandRouter (chạy được trên Linux/macOS).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SWIFTC="${SWIFTC:-swiftc}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
"$SWIFTC" -swift-version 5 \
  "$ROOT/Sources/Services/Hybrid/HybridTypes.swift" \
  "$ROOT/Sources/Services/Hybrid/CommandRouter.swift" \
  "$ROOT/scripts/tests/main.swift" \
  -o "$OUT/router-test"
"$OUT/router-test"
