# Checkpoint v0.4.0 — Kiểm toán (2026-12-11)

## Mục tiêu phiên
Bắt đầu v0.4.0 đúng quy trình prompt: kiểm định có bằng chứng trước khi sửa. **Chưa sửa mã.**

## Nền mã nguồn
- `main`: `335a157` (feat hybrid Linux) + `9925061` (docs v0.3.0), nền trước đó `b3dab25` (v0.2.0).
- **Chưa có build/CI/tag nào cho v0.3.0.**
- Sản phẩm phiên: `docs/AUDIT-v0.4.0.md` (~390 dòng, 1 P0 / 34 P1 / 21 P2).

## Bằng chứng đã chạy
- `scripts/verify_static.sh` → pass: parse 70 file Swift, typecheck lõi Foundation, Python AST/harness,
  plist, CA, `verify_protocols` (SSE, retry, checkpoint, HTTP header, Mach-O, SQLite, ZIP).
- `scripts/test_router.sh` (với `build/toolchain/root/usr/bin/swiftc`) → `ROUTER_TESTS_OK`.
- `gh release view linux-images-v1` → *release not found*.
- `gh run list --workflow build-linux-images.yml` → HTTP 404 (workflow chưa có trên remote).
- CI gần nhất: run `48768414853` (v0.2.0), success; không có run cho v0.3.0.

## Kết luận chính
- **P0 AD-D01:** không tạo được môi trường Linux: `LinuxEnvironmentManager.manifestURL` 404,
  `Resources/environments.json` không được nhúng/khai báo, workflow tạo image chưa push.
  Hệ quả: `apt`/`apk`/gcc/git trong Alpine, hành trình SSH+apt đều không dùng được.
- **Giao diện:** ép tối hai nơi (`Info.plist:80`, `AgentDeckApp.swift:23`); `DeckTheme` chỉ có palette tối;
  `DeckSurface` (Liquid Glass) là dead code; 29 font cố định; 9 màn thiếu trạng thái trống/lỗi.
- **Mạng:** không `NetworkClient`; không idle timeout; retry sau partial stream; 500/504 không retry;
  lỗi provider bị nuốt; không `NWPathMonitor`; OAuth refresh lỗi bị `try?`.
- **Dữ liệu/bảo mật:** không schema/migration/backup/wipe; không lọc secret trong audit/ZIP.
- **Tiếng Việt:** 148 literal UI tiếng Anh; không String Catalog; không `check_strings.py`.
- **Kiểm chứng:** không test target, snapshot, XCUITest, URLProtocol; CI chỉ build.

## Giả thuyết chưa kiểm
- Build/link iOS thật của v0.3.0 chưa chạy; có thể lộ lỗi link `ios_system`/`ish` trên CI macOS.
- iSH arm64 chạy trong tiến trình app không jailbreak chưa được chứng minh.
- Mọi hành vi UI/mạng/OAuth trên thiết bị chưa kiểm.

## Tiến độ thực thi (cập nhật 2026-12-11)
- P0 hạ tầng **đã gỡ**: `build-linux-images.yml` chạy thành công (`48794092213`); release
  `linux-images-v1` có base/dev/manifest/bench; manifest trả HTTP 200, URL tuyệt đối; SHA-256 của
  `alpine-i386-base.tar.gz` khớp manifest (`621f5b08…`).
- Đã push các commit: `335a157` (hybrid), `9925061` (docs), `f63cbe4` (audit), `198202a`/`8c70d79`
  (build+QA), `df78633` (light mode/retry), `2150a0d` (target-scoped link + offline banner),
  `383f615` (ObjC `inputData` + Việt hóa + string gate), `7fc7f85` (simulator arm64 + Google client),
  `7caca87` (backup JSON/OAuth/a11y), `1c25632` (redaction + onboarding).
- Sửa build iOS qua các vòng CI: wrapper clang, `lld` cho VDSO, `HEADER_SEARCH_PATHS` phá cmark,
  selector `stdin` bị macro stdio, và slice x86_64 không có lib iSH (giờ `ARCHS=arm64`).
- Tiếng Việt: `check_strings.py --strict` = 0 chuỗi UI tiếng Anh; đã nối vào `verify_static.sh`.
- Đã làm: bỏ ép tối + light mode; iPad `.sidebarAdaptable`; banner mất mạng; `DeckSurface` dùng thật;
  retry 5xx/`Retry-After` HTTP-date/không replay stream; map lỗi provider; refresh OAuth báo hết hạn;
  onboarding 3 bước; redaction; backup JSON hỏng + `Config/schema.json`.
- **Đã xác nhận build:** run `48826000798` (commit `0ab7bf8`) success; run release `48826038423`
  success (`build` + `release` job). IPA `AgentDeck-iOS-unsigned.ipa` **30.510.849 byte**,
  SHA-256 `bf00e30152b970fc88e17a218d4bf7591ad0a39ce13ff294eaf263de23daf228`, build 46,
  `CFBundleShortVersionString 0.3.0`, `MinimumOSVersion 18.0`, không `UIUserInterfaceStyle`,
  frameworks ios_system/files/shell/tar/text/awk/curl_ios/libssh2/openssl + Python, binary arm64,
  không `_CodeSignature`/mobileprovision. Release `v0.3.0` không draft/prerelease.
- **Chưa xác nhận:** chưa cài/chạy trên iPhone; chưa có ảnh chụp/snapshot; chưa test OAuth/stream thật.

## Việc tiếp theo (theo thứ tự)
1. ~~Gỡ P0 và phát hành v0.3.0~~ — **xong**: image release + IPA release `v0.3.0` (SHA ở trên).
2. A còn mở: `MultipleScenes`/đa cửa sổ, rà Light mode trên thiết bị, rollout Dynamic Type cho các
   font cố định còn lại; snapshot để chứng minh.
3. C còn mở: gom về một `NetworkClient`, Local Network bị từ chối → hướng dẫn Cài đặt, SSH/keepalive,
   thông báo cục bộ khi Agent xong, `handleEventsForBackgroundURLSession`.
4. B/D còn mở: đủ 4 trạng thái cho 9 màn, Tạo lại/Sửa/Chia sẻ tin nhắn, nhiều tab terminal + pinch,
   test từng lệnh `help`, `git clone` (hoặc giữ từ chối có ghi rõ).
5. F/G còn mở: migration test có fixture, UI Sao lưu/Khôi phục/Xóa toàn bộ, String Catalog đầy đủ.
6. T: snapshot/XCUITest/URLProtocol, chạy simulator iOS 18/26; `QA-CHECKLIST.md` đã có (40 bước).
7. Sau khi hết P1: đổi `MARKETING_VERSION` 0.4.0 và bỏ assert `"0.3.0"` trong `scripts/verify_static.py`.

## Giới hạn
Không có macOS/Xcode/simulator/iPhone trong phiên. Mọi mục trong audit ghi “chưa chạy” không phải “đạt”.
