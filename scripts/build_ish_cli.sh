#!/usr/bin/env bash
# Build iSH CLI trên Linux để tạo/kiểm tra image. CI dùng clang+lld;
# nếu máy không có clang, dùng gcc -m32 cho VDSO (đã kiểm chứng trên Ubuntu 26.04).
# Yêu cầu: meson, ninja, libsqlite3-dev, libarchive-dev, clang, lld.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SRC="$ROOT/Vendor/ish-src"
BUILD="$ROOT/Vendor/ish/build-linux"
[[ -d "$SRC" ]] || { echo "Chạy scripts/fetch_ish.sh trước." >&2; exit 1; }

if ! command -v meson >/dev/null; then
  echo "Thiếu meson (pip install meson hoặc apt install meson)." >&2
  exit 1
fi
if ! command -v ninja >/dev/null; then
  echo "Thiếu ninja." >&2
  exit 1
fi

# libarchive: meson tìm pkg-config; nếu không có, thử đường dẫn Homebrew/apt thường gặp.
if ! pkg-config --exists libarchive 2>/dev/null; then
  for prefix in /usr/lib/x86_64-linux-gnu /usr/lib/aarch64-linux-gnu; do
    if [[ -f "$prefix/libarchive.so" && -f /usr/include/archive.h ]]; then
      export LIBRARY_PATH="$prefix${LIBRARY_PATH:+:$LIBRARY_PATH}"
      break
    fi
  done
fi

if ! command -v clang >/dev/null || ! command -v ld.lld >/dev/null; then
  echo "Không thấy clang+lld; dùng gcc -m32 cho VDSO (chỉ khi vá tạm vdso/meson.build)." >&2
  echo "Trên CI nên cài: apt-get install -y clang lld libsqlite3-dev libarchive-dev ninja-build" >&2
  exit 2
fi

if [[ ! -f "$BUILD/build.ninja" ]]; then
  meson setup "$BUILD" "$SRC" -Dkernel=ish -Dengine=asbestos --buildtype=release
fi
ninja -C "$BUILD" ish tools/fakefsify
ls -lh "$BUILD/ish" "$BUILD/tools/fakefsify"
