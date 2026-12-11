# Đo đạc Linux/giả lập — 2026-12-11

Mọi số dưới đây đo trên **CI Linux (Ubuntu 26.04, x86_64, kernel 7.0)** bằng iSH CLI dựng từ
`ish-app/ish@35bf43d137364ebbbc155be7d1d7aa980b49333d`, Alpine **3.25.0 x86**. Đây là bằng chứng cho
engine/image, **không phải** số đo trên iPhone. Số trên iPhone sẽ được ghi riêng khi có phản hồi thiết bị.

## 1. Image

| Image | Dung lượng `.tar.gz` | Dung lượng fakefs sau giải nén | Nội dung |
|---|---:|---:|---|
| `alpine-i386-base` | **5.129.225 byte (4,9 MiB)** | 13 MiB | busybox, bash, coreutils, `/etc/resolv.conf` |
| `alpine-i386-dev` | **144.235.408 byte (137,5 MiB)** | 401 MiB | base + git, python3, py3-pip, build-base, curl, wget, vim, nano, tmux, openssh-client, file, less, htop, sqlite, openssl, jq (test) |

SHA-256 (do script tạo, khớp `environments.json`):

- base: `80fa50aca9cabd7437c930adb4af39093a720b7177786514395e8a41480cea3c`
- dev: `4454a460b7beff29ea1679aa07e7f0bf61e386847687d1f93f76fefe6df3694e`

Alpine minirootfs nguồn: `alpine-minirootfs-3.25.0-x86.tar.gz`,
SHA-256 `61ac1cc5ade20a8ffdfd7d021924448b9967498e00e1912eed1106ed8aeaa030`.

## 2. Lệnh chạy trong iSH CLI

Lệnh đo bằng `scripts/build_linux_images.sh` (mỗi dòng là một lần khởi động iSH + `/bin/sh -c`):

| Lệnh | Thời gian | Kết quả |
|---|---:|---|
| `uname -a; apk --version; echo hello` (base) | **0,074 s** | `4.20.69-ish ... i686 Linux`, `apk-tools 3.0.11-r0` |
| `apk update && apk add --no-cache jq && jq --version` (dev) | **15,389 s** | `jq-1.8.2` |
| `gcc hello.c -o hello && ./hello` (dev) | **0,717 s** | in `hello-native` |
| `python3 -c "import sqlite3; print(...)"` (dev) | **0,717 s** | Python 3.14.11, SQLite 3.54.1 |
| `git clone --depth 1 https://github.com/octocat/Hello-World.git` (dev) | **1,977 s** | có `README` |
| `echo hi` (dev, sau khi đã boot) | **0,00 s** | — |
| Bảng 52 lệnh (`scripts/test_linux_commands.sh`) | **52/52 đạt** | coreutils, grep/sed/awk, tar/gzip, jq, python3, gcc, git, curl, wget, vim, nano, tmux, ssh, htop, sqlite3, openssl |
| `scripts/test_router.sh` | **ROUTER_TESTS_OK** | builtin/native/emulated/remote, interactive ưu tiên PTY, override route.json |
| `python3 -c "print(1+1)"` (dev) | **0,48 s** | — |

Ghi chú gcc: Alpine 15.2.0 trong iSH cần `COMPILER_PATH` trỏ tới
`/usr/libexec/gcc/i586-alpine-linux-musl/15.2.0` (script ghi vào `/etc/profile.d/agentdeck.sh`).
Không có biến này, `gcc` báo `cannot execute 'cc1'` dù `cc1` tồn tại.

## 3. Cầu nối iSH trong tiến trình (`Sources/Bridge/IshBridge.c`)

Cùng file C dùng cho app iOS được biên dịch trên Linux với `libish.a`, `libish_emu.a`, `libfakefs.a`
và chạy thật:

| Kiểm tra | Kết quả |
|---|---|
| `ish_bridge_boot(<fakefs>, /tmp)` | 0 (thành công) |
| `ish_bridge_start(["/bin/sh","-c","echo hello; uname -a; pwd; echo HOME=$HOME"])` | in đúng `hello`, `i686 Linux`, `/`, `HOME=/root`; status 0 |
| Ghi/đọc qua PTY: `read x; echo GOT:$x` + gửi `hi\n` | in `GOT:hi`, status 0 |
| Mount `/workspace` và `/root` bằng `do_mount(&realfs, …)` | `ls /workspace` thấy tệp host; ghi `bridge-write.txt` từ guest thì host đọc được; `echo $HOME` → `/root`, ghi vào `$HOME` thấy trên host |
| Giải nén image bằng `agentdeck_untar_gz` rồi boot lại | boot được, `cat /etc/alpine-release` → `3.25.0` |
| Đóng gói lại bằng `agentdeck_tar_gz` rồi giải nén | `diff -r` không khác, boot được |

## 4. Chưa đo / chưa xác minh

- Tốc độ **native** (`ios_system`) trên iPhone: cần build macOS + chạy thiết bị. Script CI dựng
  framework nhưng không đo trên Linux.
- iSH iOS (arm64, framework tĩnh) chưa build/chạy trên iPhone trong phiên này; CI macOS sẽ build,
  nhưng chỉ thiết bị mới xác nhận được.
- QEMU/TCI Debian arm64: chưa nhúng, chưa đo (L3b).
- Dung lượng IPA sau khi thêm ios_system + iSH: CI sẽ in; ước tính tăng 60–120 MB (framework ios_system
  ~30 MB nén + iSH ~5 MB).

## 5. Lệnh tái lập

```bash
bash scripts/fetch_ish.sh
bash scripts/build_ish_cli.sh                         # cần clang/lld/sqlite/archive/meson
ISH_BIN="$PWD/Vendor/ish/build-linux/ish" \
FAKEFSIFY="$PWD/Vendor/ish/build-linux/tools/fakefsify" \
bash scripts/build_linux_images.sh
```

Kết quả: `build/linux-images/{alpine-i386-base,alpine-i386-dev}.tar.gz`,
`environments.json`, `bench.txt`.
