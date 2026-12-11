# Checkpoint v0.2.0 (2026-12-11)

## Mục tiêu
Đưa AgentDeck-iOS từ v0.1.0 (cài trên iPhone nhưng apt/terminal/agent/login hỏng) lên v0.2.0 trong đó mọi
tính năng hiển thị phải chạy thật hoặc bị khóa/ghi rõ “Cần SSH/PC Bridge”, không có thông báo thành công giả.

## Trạng thái mã nguồn
- Nhánh `main`, nền trước phiên: `2579938`.
- Commit chính: `b229f08` (chẩn đoán/crash), `304e7b9` (AuthKit), `5ac3bc2` (pkg doctor), `abad999`
  (tar/gzip), `57894d1` (port 1457), `2476564` (audit tool), `b9a3c92` (capability matrix/verifier),
  `25aa8d6` (tách AuthKit), `bedf54c` (sys.path), `f10d4d8` (bỏ badge giả), `6a7e4e4` (loại module test).
- Phiên bản: `0.2.0`; `CURRENT_PROJECT_VERSION` do CI cấp từ run number.

## Bằng chứng đã xác minh
- OAuth OpenAI: `openai/codex@a68d0012f4` — `codex-rs/login/src/auth/manager.rs` (client
  `app_EMoamEEZ73f0CkXaXp7hrann`, token URL), `.../server.rs` (scope, tham số, callback
  `127.0.0.1:1455/auth/callback`, fallback 1457, đổi id_token → `openai-api-key`).
- OAuth Google: `google-gemini/gemini-cli@3b93d2adad` — `packages/core/src/code_assist/oauth2.ts`
  (client công khai, scope cloud-platform, loopback `/oauth2callback`).
- Google bắt buộc `client_secret`: gọi thật `POST https://oauth2.googleapis.com/token` không secret trả
  `invalid_request: client_secret is missing`; có secret trả `invalid_grant` (mã giả) ⇒ secret bắt buộc.
- `pip download --only-binary=:all: --platform=any cowsay` chạy được trên host ⇒ cờ resolver hợp lệ.
- `scripts/verify_static.py` pass cục bộ (AST Python, plist, CA, secret scan, version, quyền tiếng Việt).
- SwiftTerm 1.99.5 có `setMarkedText`/`unmarkText` và xử lý marked text ⇒ không cần vá IME.

## Chưa kiểm chứng trên thiết bị
- Mọi luồng UI/Python/pip/OAuth/agent trên iPhone thật.
- Google OAuth chỉ bật khi build có `GOOGLE_OAUTH_CLIENT_SECRET` (repo secret) hoặc secret lưu Keychain.
- Crash handler ghi được log sau SIGSEGV thực tế hay không.
- cài `requests`, `cowsay` từ PyPI trên thiết bị.

## Chưa triển khai (ghi rõ trong app)
- SSH native, ios_system, WASM runtime; apt/gcc/ffmpeg/docker chỉ qua Remote Bridge HTTPS.
- `git clone` từ mạng (git hiện là snapshot `.agentgit`).
- Anthropic Messages adapter (chưa thêm provider Anthropic).

## Phát hành
- GitHub Release `v0.2.0` (không draft, không prerelease), tạo bởi run `48765998104`
  (`workflow_dispatch`, build + release đều success).
- `AgentDeck-iOS-unsigned.ipa`: 26.404.937 byte, arm64, không mobileprovision/`_CodeSignature`.
- SHA-256: `ccc02a157446638faaaf5d9ce3de789decf9e337cb32382b9c097b3314d7f303` (tải lại và `sha256sum -c` OK).
- `Info.plist`: `0.2.0`, build `36`, `CFBundleDevelopmentRegion=vi`, không ATS arbitrary.
- `AgentDeckGoogleClientSecret` trong IPA là chuỗi rỗng ⇒ nút đăng nhập Google bị khóa trong bản này; thêm
  repo secret rồi build lại, hoặc dán secret vào Keychain trong app.
- `python-stdlib/test/` (≈30,8 MB chưa nén) vẫn còn trong IPA; các extension test bị cấm đã bị loại.
  Đây là chỗ giảm dung lượng tiếp theo, không ảnh hưởng chức năng.

## Việc tiếp theo
1. Cài IPA đã tải từ Release trên iPhone (SideStore/AltStore/Feather) — phần chưa kiểm chứng duy nhất còn lại.
2. Chạy checklist: Terminal (tar/gzip, pipe), `pkg doctor`, `apt install cowsay`,
   ChatGPT login, API key + Kiểm tra kết nối, Agent tạo/chạy `hello.py`, xuất ZIP chẩn đoán.
3. Nếu Google login cần thiết: thêm repo secret `GOOGLE_OAUTH_CLIENT_SECRET` (lấy từ OAuth client
   installed-app mà bạn có quyền dùng) hoặc dán secret trong app, rồi build/đăng nhập lại.
4. Ghi log/crash thật vào `Diagnostics` trước khi tuyên bố bất kỳ mục nào đã chạy trên thiết bị.
5. Sau khi có phản hồi thiết bị: sửa theo lỗi thật, cân nhắc giảm IPA bằng cách bỏ `python-stdlib/test`.
