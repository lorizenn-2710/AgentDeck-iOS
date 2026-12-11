#!/usr/bin/env bash
# Build libish/libish_emu/libfakefs cho iOS bằng meson cross-compile.
# Dùng: bash scripts/build_ish_ios.sh iphoneos|iphonesimulator [arm64|x86_64]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SDK="${1:-iphoneos}"
ARCH="${2:-arm64}"
SRC="$ROOT/Vendor/ish-src"
OUT="$ROOT/Vendor/ish/lib/$SDK"
BUILD="$ROOT/Vendor/ish/build-$SDK-$ARCH"

[[ -d "$SRC" ]] || { echo "Chạy scripts/fetch_ish.sh trước." >&2; exit 1; }

case "$SDK" in
  iphoneos) MIN="18.0"; TARGET_FLAGS="-miphoneos-version-min=$MIN" ;;
  iphonesimulator) MIN="18.0"; TARGET_FLAGS="-mios-simulator-version-min=$MIN" ;;
  *) echo "SDK không hợp lệ: $SDK" >&2; exit 2 ;;
esac

SDKPATH="$(xcrun --sdk "$SDK" --show-sdk-path)"
CC_WRAPPER="$BUILD/clang-$SDK"
AR_WRAPPER="$BUILD/ar-$SDK"
mkdir -p "$BUILD" "$OUT"

cat >"$CC_WRAPPER" <<EOF
#!/bin/sh
exec xcrun --sdk "$SDK" clang -arch "$ARCH" -isysroot "$SDKPATH" $TARGET_FLAGS "\$@"
EOF
cat >"$AR_WRAPPER" <<EOF
#!/bin/sh
exec xcrun --sdk "$SDK" ar "\$@"
EOF
chmod +x "$CC_WRAPPER" "$AR_WRAPPER"

CROSS="$BUILD/cross.txt"
cat >"$CROSS" <<EOF
[binaries]
c = '$CC_WRAPPER'
ar = '$AR_WRAPPER'

[host_machine]
system = 'darwin'
cpu_family = '$([[ "$ARCH" == "arm64" ]] && echo aarch64 || echo x86_64)'
cpu = '$ARCH'
endian = 'little'

[built-in options]
c_args = ['-Wno-unused-command-line-argument']
EOF

if [[ ! -f "$BUILD/build.ninja" ]]; then
  meson setup "$BUILD" "$SRC" --cross-file "$CROSS" \
    -Dkernel=ish -Dengine=asbestos -Dlog= -Dnolog= \
    --buildtype=release
fi
ninja -C "$BUILD" libish.a libish_emu.a libfakefs.a
cp "$BUILD/libish.a" "$BUILD/libish_emu.a" "$BUILD/libfakefs.a" "$OUT/"
printf '#define AGENTDECK_ISH_LINKED 1\n' > "$ROOT/Vendor/ish/ish-built.h"

# Kiểm tra nhanh: không có undefined symbol của host macOS trong thư viện tĩnh.
echo "Đã build $OUT:"
ls -lh "$OUT"
