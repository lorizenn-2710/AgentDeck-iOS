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
- **Chưa xác nhận:** CI build iOS vẫn đang xử lý (run 6/7); chưa có IPA xanh, chưa có ảnh, chưa chạy iPhone.

## Việc tiếp theo (theo thứ tự)
1. Push `main`; chạy `gh workflow run build-linux-images.yml` để có release `linux-images-v1` + manifest
   tuyệt đối; sau đó `build-ipa.yml` cho 0.3.0 và gỡ P0.
2. Workstream A: bỏ `preferredColorScheme`/plist Dark, thêm theme semantic + Light, iPad
   `sidebarAdaptable`/multi-scene, Dynamic Type, accessibility label.
3. Workstream C: `NetworkClient` (15 s/60 s idle), retry đúng luật + `Retry-After` HTTP-date,
   map lỗi provider, `NWPathMonitor`, refresh OAuth có trạng thái, background session + thông báo.
4. Workstream B/D: onboarding, 4 trạng thái, chat/terminal gaps, sửa nhãn phím âm lượng,
   test từng lệnh `help`.
5. F/G: schema + migration + backup/wipe, redaction, String Catalog + CI gate.
6. T: snapshot/XCUITest/URLProtocol, iOS 18/26 simulator, `docs/QA-CHECKLIST.md`.
7. Đổi `MARKETING_VERSION` 0.4.0 và bỏ assert `"0.3.0"` trong `scripts/verify_static.py:36`.

## Giới hạn
Không có macOS/Xcode/simulator/iPhone trong phiên. Mọi mục trong audit ghi “chưa chạy” không phải “đạt”.
