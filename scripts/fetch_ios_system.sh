#!/usr/bin/env bash
# Tải đúng các framework ios_system đã pin vào Vendor/ios_system.
# Không build, không sửa; chỉ tải + kiểm SHA-256 + giải nén.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DEST="$ROOT/Vendor/ios_system"
TAG="v3.0.6"
BASE="https://github.com/holzschu/ios_system/releases/download/$TAG"
COMMIT="922d0912973891724ce32e0026a6ba1e45de33d2"

# name|sha256|url
FRAMEWORKS=(
  "ios_system|c9c6dc4cde45cc271ccc8bd0553ce4d3149eced1f0ee3d9e0ce01885d93526e6|$BASE/ios_system.xcframework.zip"
  "files|5db63958f686cc79f107bafd0d50feff32fb2b64d0dd976478c5dd405f7600b0|$BASE/files.xcframework.zip"
  "shell|89da3b8bd7f83e42a2311aeac54c38acc7a2f9c2fc0d0d27f75897b393cdfec2|$BASE/shell.xcframework.zip"
  "tar|74146ae19720d3d885d181bce4be2b6b92f11d306a47aa07486bf0dd35fc8f68|$BASE/tar.xcframework.zip"
  "text|9eef16c23ddaa03d5f28ce2183737b1dbdcfb06e6dc46035a404d9e0f3828604|$BASE/text.xcframework.zip"
  "awk|675d3b2e3b5ba60ae1a727528b2cf5e11eda262d404c1e9708dc7e061898df86|$BASE/awk.xcframework.zip"
  "curl_ios|f9a74e005115aad3b51dd8daa2fb4727eb8425018805d7dd2973e598af65f968|$BASE/curl_ios.xcframework.zip"
  # curl_ios phụ thuộc hai framework động này; thiếu chúng app crash lúc dyld.
  "libssh2|cacfe1789b197b727119f7e32f561eaf9acc27bf38cd19975b74fce107f868a6|https://github.com/holzschu/libssh2-apple/releases/download/v1.11.0/libssh2-dynamic.xcframework.zip"
  "openssl|329e8317cf9bee8e138da5d032330a7a1bd2473cf44c9c083cb2f0636abb8b80|https://github.com/holzschu/openssl-apple/releases/download/v1.1.1w/openssl-dynamic.xcframework.zip"
)

mkdir -p "$DEST"

verify() {
  local file="$1" expected="$2"
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    echo "SHA-256 sai cho $file" >&2
    echo "  mong đợi: $expected" >&2
    echo "  thực tế : $actual" >&2
    return 1
  fi
}

for entry in "${FRAMEWORKS[@]}"; do
  IFS='|' read -r name checksum url <<<"$entry"
  if [[ -d "$DEST/$name.xcframework" ]]; then
    continue
  fi
  archive="$DEST/$name.xcframework.zip"
  if [[ ! -f "$archive" ]]; then
    echo "Tải $name.xcframework.zip"
    curl -fLsS --retry 3 --connect-timeout 20 --max-time 600 "$url" -o "$archive.part"
    mv "$archive.part" "$archive"
  fi
  verify "$archive" "$checksum"
  unzip -q "$archive" -d "$DEST"
  rm -f "$archive"
done

# Hai dictionary do ios_system đọc lúc khởi động; lấy từ đúng commit neo.
for item in commandDictionary.plist extraCommandsDictionary.plist; do
  file="$ROOT/Resources/$item"
  if [[ ! -f "$file" ]]; then
    curl -fLsS --retry 3 --connect-timeout 20 --max-time 120 \
      "https://raw.githubusercontent.com/holzschu/ios_system/$COMMIT/Resources/$item" -o "$file.part"
    mv "$file.part" "$file"
  fi
done
{
  shasum -a 256 "$ROOT/Resources/commandDictionary.plist" \
    "$ROOT/Resources/extraCommandsDictionary.plist"
} >>"$DEST/checksums.txt"

# Flatten framework cho SDK hiện tại: xcodebuild cần -F trỏ tới thư mục chứa .framework.
flatten() {
  local sdk="$1" primary="$2" fallback="$3"
  local out="$DEST/current-$sdk"
  rm -rf "$out"
  mkdir -p "$out"
  for entry in "${FRAMEWORKS[@]}"; do
    IFS='|' read -r name _ _ <<<"$entry"
    local source="$DEST/$name.xcframework/$primary/$name.framework"
    if [[ ! -d "$source" && -n "$fallback" ]]; then
      source="$DEST/$name.xcframework/$fallback/$name.framework"
    fi
    if [[ -d "$source" ]]; then
      cp -R "$source" "$out/"
    else
      echo "Thiếu slice cho $name ($sdk)" >&2
      exit 1
    fi
  done
  echo "$out"
}

flatten iphoneos ios-arm64 ios-arm64_arm64e >/dev/null
flatten iphonesimulator ios-arm64_x86_64-simulator "" >/dev/null

echo "ios_system + libssh2 + openssl đã sẵn sàng trong $DEST."
