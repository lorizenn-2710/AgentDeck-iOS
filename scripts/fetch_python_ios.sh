#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p Vendor Resources
stage="$(mktemp -d "$PWD/Vendor/.python.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

fetch() {
  curl --proto '=https' --proto-redir '=https' -fLSs --retry 3 --max-time 180 "$1" -o "$3"
  printf '%s  %s\n' "$2" "$3" | shasum -a 256 -c -
}

fetch https://github.com/beeware/Python-Apple-support/releases/download/3.13-b18/Python-3.13-iOS-support.b18.tar.gz \
  d06acf2a9c7964a8689566353a0e707402eff822037de5e29ba0e16040f7047d "$stage/support.tar.gz"
tar -xzf "$stage/support.tar.gz" -C "$stage"
xc="$stage/Python.xcframework"
test -f "$xc/lib/python3.13/encodings/__init__.py"
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
  test -f "$xc/$slice/Python.framework/Headers/Python.h"
  for module in _ssl _sqlite3 _asyncio zlib _hashlib; do
    compgen -G "$xc/$slice/lib-arm64/python3.13/lib-dynload/$module.*.so" >/dev/null
  done
done
fetch https://files.pythonhosted.org/packages/de/f0/c81e05b613866b76d2d1066490adf1a3dbc4ee9d9c839961c3fc8a6997af/pip-26.0.1-py3-none-any.whl \
  bdb1b08f4274833d62c1aa29e20907365a2ceb950410df15fc9521bad440122b "$stage/pip.whl"
printf '%s  %s\n' e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12 Resources/cacert.pem | shasum -a 256 -c -
if [[ -d Vendor/Python.xcframework ]]; then mv Vendor/Python.xcframework "$stage/previous.xcframework"; fi
mv "$xc" Vendor/Python.xcframework
mv "$stage/pip.whl" Resources/pip.whl
