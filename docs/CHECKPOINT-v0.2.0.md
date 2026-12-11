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

## Việc tiếp theo
1. Theo dõi CI cho commit `6a7e4e4`; sửa lỗi biên dịch nếu có.
2. Dispatch release `v0.2.0` và tải IPA, đối chiếu SHA-256.
3. Chạy checklist trên iPhone: Terminal (tar/gzip, pipe), `pkg doctor`, `apt install cowsay`,
   ChatGPT login, API key + Kiểm tra kết nối, Agent tạo/chạy `hello.py`, xuất ZIP chẩn đoán.
4. Ghi lại log/crash thật vào `Diagnostics` trước khi tuyên bố bất kỳ mục nào đã chạy trên thiết bị.
