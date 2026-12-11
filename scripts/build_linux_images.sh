#!/usr/bin/env bash
# Tạo image fakefs Alpine i386 + manifest environments.json + số đo.
# Chạy trên Linux với iSH CLI (scripts/build_ish_cli.sh).
#
# Dùng:
#   bash scripts/build_linux_images.sh
#   BASE_URL=https://github.com/<owner>/<repo>/releases/download/linux-images-v1 \
#     bash scripts/build_linux_images.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
ISH_BIN="${ISH_BIN:-$ROOT/Vendor/ish/build-linux/ish}"
FAKEFSIFY="${FAKEFSIFY:-$ROOT/Vendor/ish/build-linux/tools/fakefsify}"
WORK="${WORK:-$ROOT/build/linux-images}"
BASE_URL="${BASE_URL:-}"
ALPINE_VERSION="3.25.0"
ALPINE_FILE="alpine-minirootfs-$ALPINE_VERSION-x86.tar.gz"
ALPINE_URL="https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86/$ALPINE_FILE"
ALPINE_SHA256="61ac1cc5ade20a8ffdfd7d021924448b9967498e00e1912eed1106ed8aeaa030"

[[ -x "$ISH_BIN" ]] || { echo "Thiếu iSH CLI: $ISH_BIN" >&2; exit 1; }
[[ -x "$FAKEFSIFY" ]] || { echo "Thiếu fakefsify: $FAKEFSIFY" >&2; exit 1; }
mkdir -p "$WORK"
cd "$WORK"

if [[ ! -f "$ALPINE_FILE" ]]; then
  curl -fLsS --retry 3 --connect-timeout 20 --max-time 300 "$ALPINE_URL" -o "$ALPINE_FILE.part"
  mv "$ALPINE_FILE.part" "$ALPINE_FILE"
fi
echo "$ALPINE_SHA256  $ALPINE_FILE" | sha256sum -c -

guest() { # guest <root> <script>
  "$ISH_BIN" -f "$1" /bin/sh -c "$2"
}

prepare_root() { # prepare_root <dir>
  local root="$1"
  rm -rf "$root"
  "$FAKEFSIFY" "$ALPINE_FILE" "$root" >/dev/null
  # shellcheck disable=SC2016
  guest "$root" '
    set -e
    printf "nameserver 8.8.8.8\nnameserver 1.1.1.1\n" > /etc/resolv.conf
    mkdir -p /etc/profile.d
    cat > /etc/profile.d/agentdeck.sh <<"EOF"
# AgentDeck: gcc của Alpine cần COMPILER_PATH khi chạy trong iSH.
GCC_CC1="$(find /usr/libexec/gcc -name cc1 -type f 2>/dev/null | head -n 1)"
if [ -n "$GCC_CC1" ]; then
  export COMPILER_PATH="${GCC_CC1%/*}"
  case ":$PATH:" in *":${GCC_CC1%/*}:"*) ;; *) PATH="${GCC_CC1%/*}:$PATH"; export PATH ;; esac
fi
EOF
    echo "Alpine $0" > /etc/agentdeck-release
  '
}

test_and_bench() { # test_and_bench <name> <root> <command>
  local name="$1" root="$2" command="$3"
  local start end status
  start="$(date +%s.%N)"
  if guest "$root" "$command" >/dev/null 2>&1; then status=ok; else status=fail; fi
  end="$(date +%s.%N)"
  awk -v n="$name" -v c="$command" -v s="$status" -v a="$start" -v b="$end" \
    'BEGIN { printf "%s|%s|%.3f|%s\n", n, c, b-a, s }' >>"$WORK/bench.txt"
}

pack() { # pack <dir> <archive>
  local root="$1" archive="$2"
  tar -czf "$archive" -C "$root" data meta.db
}

size_of() { stat -c '%s' "$1"; }

BASE_ROOT="$WORK/alpine-i386-base"
DEV_ROOT="$WORK/alpine-i386-dev"
: >"$WORK/bench.txt"

echo "[1/4] Alpine base"
prepare_root "$BASE_ROOT"
guest "$BASE_ROOT" 'set -e; apk add --no-cache bash coreutils >/dev/null; rm -rf /var/cache/apk/*'
test_and_bench "alpine-base" "$BASE_ROOT" 'uname -a; apk --version; echo hello'
pack "$BASE_ROOT" "$WORK/alpine-i386-base.tar.gz"

echo "[2/4] Alpine dev"
rm -rf "$DEV_ROOT"
cp -a "$BASE_ROOT" "$DEV_ROOT"
guest "$DEV_ROOT" '
  set -e
  apk add --no-cache build-base python3 py3-pip git curl wget vim nano tmux \
    openssh-client file less htop sqlite openssl >/dev/null
  rm -rf /var/cache/apk/*
'
test_and_bench "alpine-dev" "$DEV_ROOT" 'apk update >/dev/null && apk add --no-cache jq >/dev/null && jq --version'
test_and_bench "alpine-dev" "$DEV_ROOT" '
  cat > /tmp/hello.c <<"EOF"
#include <stdio.h>
int main(void) { printf("hello-native\n"); return 0; }
EOF
  . /etc/profile.d/agentdeck.sh
  gcc /tmp/hello.c -o /tmp/hello && /tmp/hello'
test_and_bench "alpine-dev" "$DEV_ROOT" 'python3 -c "import sqlite3,sys; print(sys.version.split()[0], sqlite3.sqlite_version)"'
test_and_bench "alpine-dev" "$DEV_ROOT" 'cd /tmp && rm -rf Hello-World && git clone --depth 1 https://github.com/octocat/Hello-World.git >/dev/null 2>&1 && test -f Hello-World/README'
pack "$DEV_ROOT" "$WORK/alpine-i386-dev.tar.gz"

echo "[3/4] Manifest"
BASE_SIZE="$(size_of "$WORK/alpine-i386-base.tar.gz")"
DEV_SIZE="$(size_of "$WORK/alpine-i386-dev.tar.gz")"
BASE_SHA="$(sha256sum "$WORK/alpine-i386-base.tar.gz" | awk '{print $1}')"
DEV_SHA="$(sha256sum "$WORK/alpine-i386-dev.tar.gz" | awk '{print $1}')"
python3 - "$WORK/environments.json" "$BASE_URL" "$BASE_SIZE" "$BASE_SHA" "$DEV_SIZE" "$DEV_SHA" "$ALPINE_VERSION" <<'PY'
import json, sys
path, base_url, base_size, base_sha, dev_size, dev_sha, version = sys.argv[1:]
url = base_url.rstrip("/") + "/" if base_url else ""
manifest = {
    "schema": 1,
    "generated": "CI",
    "images": [
        {"id": "alpine-i386-base", "name": "Alpine nhẹ", "engine": "ish",
         "distribution": "alpine", "architecture": "i386", "version": version,
         "size": int(base_size), "sha256": base_sha,
         "url": url + "alpine-i386-base.tar.gz",
         "note": "busybox + bash + coreutils; dùng cho lệnh Linux cơ bản"},
        {"id": "alpine-i386-dev", "name": "Alpine Dev", "engine": "ish",
         "distribution": "alpine", "architecture": "i386", "version": version,
         "size": int(dev_size), "sha256": dev_sha,
         "url": url + "alpine-i386-dev.tar.gz",
         "note": "git, python3, pip, gcc, curl, wget, vim, nano, tmux, ssh, htop, sqlite3, openssl"},
    ],
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

echo "[4/4] Xong"
cat "$WORK/bench.txt"
ls -lh "$WORK"/*.tar.gz "$WORK/environments.json"
