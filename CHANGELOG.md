# Changelog

## 0.2.0 — build 27

### Sửa lỗi gốc

- **Crash & chẩn đoán**: handler C async-signal-safe cho SIGSEGV/SIGABRT/SIGBUS/SIGILL/SIGFPE/SIGTRAP, nhận MetricKit
  (crash/hang/CPU/disk), xuất ZIP thật ngay trong app. Shell có watchdog 150 giây và giới hạn output.
- **Đăng nhập**: thay `AuthSessionService` bằng `AuthKit`. Không còn bắt người dùng nhập Client ID.
  - ChatGPT: OAuth PKCE của `openai/codex`, loopback `127.0.0.1:1455/auth/callback`, đổi `id_token` thành API key.
  - Google: loopback `127.0.0.1:<port>/oauth2callback`; cần `GOOGLE_OAUTH_CLIENT_SECRET` do Google bắt buộc secret
    cho installed-app. Thiếu secret thì nút bị khóa và app chỉ rõ.
  - Thêm Kiểm tra kết nối (`/models`), nhập `auth.json`/`oauth_creds.json` từ PC, refresh token.
- **Gói**: `pkg doctor` và chẩn đoán tự động khi pip lỗi (Python, site-packages, CA, OpenSSL, pip import, PyPI).
- **Shell**: `tar`, `gzip`, `gunzip` chạy thật trong CPython; agent được dùng `curl`/`pkg`/`apt` qua tool `sh`.
- **Agent**: mỗi lần gọi tool được ghi vào Chẩn đoán (kể cả khi bị từ chối), giúp thấy ngay vì sao tool không chạy.
- **Provider**: thêm DeepSeek, Groq, xAI, Mistral (OpenAI-compatible).
- **UI**: màn Trạng thái tính năng nêu rõ Chạy thật / Chưa kiểm chứng / Cần Bridge; mô tả quyền hệ thống bằng tiếng Việt.
- **CI**: `GOOGLE_OAUTH_CLIENT_SECRET` được truyền từ repo secret, không nằm trong mã nguồn.

### Giới hạn đã biết

- Chưa kiểm chứng trên iPhone thật trong phiên này; mọi mục chưa có phản hồi thiết bị đều ghi “Chưa kiểm chứng”.
- Không có SSH native và không có apt Debian native; chỉ Remote Bridge HTTPS.
- `git` là snapshot cục bộ, không clone từ mạng và không tương thích repo Git thật.
- Google OAuth chỉ hoạt động khi build/Keychain có client secret.

## 0.1.0 — build 26

- Bản đầu: SwiftTerm, Runestone, CPython 3.13 nhúng, Chat Completions/Gemini REST, Vault, Camera, âm thanh.
