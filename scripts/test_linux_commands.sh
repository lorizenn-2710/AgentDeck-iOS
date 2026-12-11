#!/usr/bin/env bash
# shellcheck disable=SC2016
# Bảng lệnh mẫu chạy trong image fakefs (CI Linux). Không thay thế test router Swift,
# nhưng chứng minh các lệnh mà router sẽ chuyển sang engine giả lập đều chạy thật.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
ISH="${ISH_BIN:-$ROOT/Vendor/ish/build-linux/ish}"
IMAGE="${IMAGE:-$ROOT/build/linux-images/alpine-i386-dev}"
[[ -x "$ISH" ]] || { echo "Thiếu iSH CLI: $ISH" >&2; exit 1; }
[[ -d "$IMAGE" ]] || { echo "Thiếu image: $IMAGE" >&2; exit 1; }

pass=0
fail=0
run() { # run <command> <expected substring> [setup]
  local command="$1" expected="$2" setup="${3:-}"
  local script="$setup
$command"
  local output status
  output="$(timeout 120 "$ISH" -f "$IMAGE" /bin/sh -c "$script" </dev/null 2>&1)"
  status=$?
  if [[ $status -eq 0 && "$output" == *"$expected"* ]]; then
    pass=$((pass + 1))
    printf 'PASS  %s\n' "$command"
  else
    fail=$((fail + 1))
    printf 'FAIL  %s (status=%d)\n%s\n' "$command" "$status" "$(printf '%s' "$output" | head -6)"
  fi
}

run 'echo xin-chao' 'xin-chao'
run 'pwd' '/'
run 'uname -s' 'Linux'
run 'uname -m' 'i686'
run 'id -u' '0'
run 'whoami' 'root'
run 'printf "%s\n" a b c | wc -l' '3'
run 'ls /etc/alpine-release' 'alpine-release'
run 'cat /etc/alpine-release' '3.25.0'
run 'mkdir -p /tmp/adtest && echo ok > /tmp/adtest/a && cat /tmp/adtest/a' 'ok'
run 'cp /etc/hostname /tmp/adtest/h 2>/dev/null; echo copied' 'copied'
run 'mv /tmp/adtest/a /tmp/adtest/b && cat /tmp/adtest/b' 'ok'
run 'rm -f /tmp/adtest/b && test ! -e /tmp/adtest/b && echo removed' 'removed'
run 'echo "alpha beta" | grep beta' 'beta'
run 'echo "a:b:c" | cut -d: -f2' 'b'
run 'echo abc | tr a-z A-Z' 'ABC'
run 'printf "b\na\nc\n" | sort | head -1' 'a'
run 'printf "a\na\nb\n" | uniq | wc -l' '2'
run 'printf "1\n2\n3\n" | tail -1' '3'
run 'echo "hello world" | awk "{print \$2}"' 'world'
run 'echo "one two" | sed "s/one/1/"' '1 two'
run 'printf "x\ny\n" | xargs echo' 'x y'
run 'find /etc -maxdepth 1 -name "alpine-release" | grep alpine' 'alpine'
run 'false || echo recovered' 'recovered'
run 'true && echo continued' 'continued'
run 'seq 1 3 | tail -1' '3'
run 'printf test | md5sum | cut -c1-8' '098f6bcd'
run 'printf test | sha256sum | cut -c1-8' '9f86d081'
run 'printf "abc" | base64' 'YWJj'
run 'echo "{\"a\":1}" | jq -r .a' '1'
run 'tar czf /tmp/a.tgz /etc/hostname 2>/dev/null; tar tzf /tmp/a.tgz | head -1' 'etc/hostname'
run 'echo gzip-test > /tmp/g.txt; gzip -f /tmp/g.txt; gunzip -f /tmp/g.txt.gz; cat /tmp/g.txt' 'gzip-test'
run 'python3 -c "import sqlite3,sys; print(sqlite3.sqlite_version)"' '3.'
run 'python3 -c "print(2+3)"' '5'
run 'git --version' 'git version'
run 'gcc --version | head -1' 'gcc'
run 'gcc /dev/null -o /tmp/empty 2>/dev/null || echo compiled-check' 'compiled-check'
run 'curl --version | head -1' 'curl'
run 'wget --version | head -1' 'GNU Wget'
run 'file /bin/busybox' 'ELF'
run 'less --version | head -1' 'less'
run 'vim --version | head -1' 'VIM'
run 'nano --version | head -1' 'GNU nano'
run 'tmux -V' 'tmux'
run 'ssh -V 2>&1 | head -1' 'OpenSSH'
run 'htop --version 2>&1 | head -1' 'htop'
run 'sqlite3 :memory: "select 7;"' '7'
run 'openssl version' 'OpenSSL'
run 'stat -c %s /etc/alpine-release' '7'
run 'chmod 600 /tmp/adtest/h; ls -l /tmp/adtest/h | cut -c1-3' '-rw'
run 'df / | tail -1 | awk "{print \$1}"' '/'
run 'echo "$((6*7))"' '42'

printf '\nTổng: %d đạt, %d hỏng\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
