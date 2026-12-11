# Checkpoint v0.3.0 — Hybrid Linux (2026-12-11)

## Mục tiêu
Một terminal: lệnh có bản native trong IPA chạy native; lệnh cài từ apt/apk chạy trong Linux i386 giả
lập (iSH); `apt`/`apk` cài xong gõ thẳng tên lệnh; ưu tiên lệnh lưu ở `~/.agentdeck/route.json`.

## Trạng thái mã nguồn
- Nhánh `main`, nền trước phiên: `b3dab25` (Release v0.2.0 evidence).
- Phiên bản `0.3.0`; `CURRENT_PROJECT_VERSION` do CI cấp.
- Thay đổi chính (working tree, chưa commit trong phiên này):
  - `docs/HYBRID-DESIGN.md`, `docs/BENCH-LINUX.md`, `Vendor/README.md`
  - `Sources/Bridge/{IshBridge.c,h,IosSystemBridge.m,h,TarGz.c,h}`
  - `Sources/Services/Hybrid/{HybridTypes,IshEngine,NativeShellEngine,CommandRouter,LinuxEnvironmentManager}.swift`
  - `Sources/Views/LinuxEnvironmentsView.swift`
  - `Sources/Services/{TermuxShellEngine,SelfTestRunner}.swift`, `Sources/App/AppContainer.swift`, `Sources/Views/WorkbenchView.swift`
  - `scripts/{fetch_ios_system,fetch_ish,build_ish_ios,build_ish_cli,build_linux_images,test_linux_commands,embed_ios_system}.sh`
  - `.github/workflows/{build-ipa,build-linux-images}.yml`, `Resources/{commandDictionary,extraCommandsDictionary}.plist`

## Nguồn đã neo
- ios_system: `holzschu/ios_system@922d0912973891724ce32e0026a6ba1e45de33d2`, release `v3.0.6`
  (v3.0.7 không còn asset; checksum trùng), 7 framework + 2 dictionary.
- iSH: `ish-app/ish@35bf43d137364ebbbc155be7d1d7aa980b49333d`, GPLv3.
- a-shell: `holzschu/a-shell@b28865e338cbfcc2cf22c57bdca8f7578fd8c08a` (cách đóng gói binary target).
- UTM: `utmapp/UTM@3d4b8d8cb1ce93a8b1a9610695c12487685f0c15` (TCI/JIT; chưa nhúng QEMU).

## Bằng chứng đã chạy thật (CI Linux, 2026-12-11)
- Build iSH CLI từ commit neo, `-Dkernel=ish -Dengine=asbestos`; boot Alpine 3.25.0 x86.
- `scripts/build_linux_images.sh`: base 5.129.225 byte, dev 144.235.408 byte; SHA-256 trong
  `build/linux-images/environments.json` và `docs/BENCH-LINUX.md`.
- `apk update && apk add jq` 15,389 s; `gcc hello.c` 0,717 s; Python SQLite 0,717 s; `git clone` 1,977 s.
- `scripts/test_linux_commands.sh`: **52/52 lệnh đạt** trong image dev.
- `scripts/test_router.sh`: **ROUTER_TESTS_OK** cho builtin/native/emulated/remote, interactive, override.
- `Sources/Bridge/IshBridge.c` biên dịch trên Linux với `libish.a`/`libish_emu.a`/`libfakefs.a` và:
  boot, chạy `/bin/sh -c`, PTY input/output (`read x` → `GOT:hi`), mount `/workspace` và `/root` (home)
  hai chiều, status 0.
- `Sources/Bridge/TarGz.c`: giải nén image → boot lại; đóng gói lại → `diff -r` sạch → boot lại.

## Chưa kiểm chứng
- Build/link iOS thật: ios_system frameworks, `libish.a` arm64, `IshBridge.c` với SDK iPhoneOS,
  toàn bộ Swift/UI mới (chỉ parse cú pháp trên Linux; typecheck các file thuần Foundation bằng stub).
- Chạy trên iPhone: PTY SwiftTerm, tải nền + SHA-256 + giải nén, route.json, apt→apk, self-test Linux.
- QEMU/TCI Debian arm64 (L3b) chưa làm.

## Rủi ro / điều cần theo dõi
- CI macOS có thể lộ lỗi link (framework ios_system cần libssh2/openssl đi kèm; iSH cần `libsqlite3`).
- iSH core gọi Mach APIs; cần xác nhận chạy được trong tiến trình app không jailbreak.
- Background URLSession cần xử lý `handleEventsForBackgroundURLSession` nếu app bị kill giữa lúc tải.
- GPLv3 của iSH: chỉ sideload cá nhân; phát hành rộng phải kèm mã nguồn.

## Việc tiếp theo
1. Chạy `gh workflow run build-linux-images.yml` để đăng `linux-images-v1` + `environments.json`.
2. Chạy `gh workflow run build-ipa.yml -f release_version=0.3.0 -f publish_release=true`; sửa lỗi
   biên dịch/link nếu CI báo.
3. Cài IPA lên iPhone, chạy checklist: tạo Alpine Dev, `apt install jq`, `jq --version`, `gcc hello.c`,
   `python3`, `git clone`, `which -a`, `native ls`, `emu uname`, tải lại app giữa lúc tải image.
4. Ghi log/crash thật; chỉ đánh dấu “đạt trên iPhone” sau phản hồi thiết bị.
