#!/usr/bin/env bash
# Chép framework ios_system vào app bundle. Chạy như postBuild script của Xcode.
# Không làm gì nếu chưa chạy scripts/fetch_ios_system.sh.
set -euo pipefail

ROOT="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd -P)}"
PLATFORM="${PLATFORM_NAME:-iphoneos}"
SOURCE="$ROOT/Vendor/ios_system/current-$PLATFORM"
DESTINATION="${TARGET_BUILD_DIR:-${BUILT_PRODUCTS_DIR:-}}/${FRAMEWORKS_FOLDER_PATH:-AgentDeck.app/Frameworks}"
[[ -n "$DESTINATION" && "$DESTINATION" != "/" ]] || exit 0

[[ -d "$SOURCE" ]] || exit 0
mkdir -p "$DESTINATION"

for framework in "$SOURCE"/*.framework; do
  [[ -d "$framework" ]] || continue
  name="$(basename "$framework")"
  rm -rf "${DESTINATION:?}/$name"
  cp -R "$framework" "$DESTINATION/$name"
  # Bản build không ký; bỏ chữ ký nhúng cũ để tránh xung đột khi SideStore ký lại.
  if command -v codesign >/dev/null 2>&1; then
    codesign --remove-signature "$DESTINATION/$name" >/dev/null 2>&1 || true
  fi
done
