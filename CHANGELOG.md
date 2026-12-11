# Changelog

## 0.3.0

### Thêm — môi trường Linux lai

- **ios_system 3.0.6** (BSD-3) nhúng dạng xcframework: `ls`, `cat`, `grep`, `sed`, `awk`, `tar`, `curl`,
  `ssh`, `scp`… chạy native trong tiến trình. Tải/kiểm SHA-256 bằng `scripts/fetch_ios_system.sh`.
- **iSH** (`ish-app/ish@35bf43d1`, GPLv3) nhúng dạng thư viện tĩnh cho `iphoneos`/`iphonesimulator`.
  `Sources/Bridge/IshBridge.c` boot fakefs, mở PTY, chạy `/bin/sh`, nối input/output, mount `/workspace`
  và trả mã thoát. Không JIT, không entitlement.
- **Image Alpine i386** (`alpine-i386-base` 4,9 MiB, `alpine-i386-dev` 136 MiB) do
  `scripts/build_linux_images.sh` tạo bằng `fakefsify`, có SHA-256 và `environments.json`; workflow
  `build-linux-images.yml` đăng lên Release `linux-images-v1`.
- **CommandRouter**: tự chọn native/giả lập/remote; `native`, `emu`, `remote` để ép; `which -a` in mọi
  nơi có lệnh; ưu tiên lưu ở `~/.agentdeck/route.json`; hỗ trợ `set -o pipefail`.
- **apt → apk**: `apt update/upgrade/install/remove/search/list/show` chạy trên môi trường mặc định,
  đổi tên gói Debian → Alpine, xóa cache `which` sau khi cài/xóa.
- **UI “Môi trường Linux”** (tiếng Việt): danh sách, tạo từ image, tải nền có tiến độ/MB/s/thời gian còn
  lại, kiểm SHA-256, kiểm dung lượng trống, mở terminal PTY toàn màn hình, snapshot/khôi phục, xuất/nhập
  `.tar.gz`, đổi tên, đặt mặc định, xóa, xem dung lượng.
- **Nhập/xuất image** bằng C thuần (`Sources/Bridge/TarGz.c`): gzip + tar, chặn path escape, bỏ qua
  device/fifo; đã kiểm tra round-trip với image Alpine thật.
- **SelfTestRunner** thêm kiểm tra boot iSH, `uname`/`apk`, chia sẻ `/workspace`.

### Sửa

- `apt`/`apt-get` không còn giả làm pip; gói Python thuần vẫn dùng `pkg install`.
- Thông báo thiếu môi trường nêu đúng đường dẫn tạo môi trường, không báo “thành công” giả.

### Giao diện, mạng & dữ liệu (đưa vào bản phát hành)

- Bỏ ép giao diện tối; Light mode dùng màu semantic của hệ thống, Dark giữ 5 bảng màu OLED.
  `DeckSurface` (Liquid Glass trên iOS 26, material trên iOS 18) áp cho ô soạn tin nhắn.
- Onboarding 3 bước; `.sidebarAdaptable` cho iPad; nhãn VoiceOver cho nút icon; banner “Mất kết nối”
  theo `NWPathMonitor`.
- Việt hóa toàn bộ chuỗi UI còn lại (`check_strings.py --strict` = 0) và chặn hồi quy trong CI.
- Stream: không tự gửi lại khi đã có chữ; retry 500/504; đọc `Retry-After` dạng HTTP-date; map
  `error.code/type/status` sang tiếng Việt; refresh OAuth thất bại báo “đăng nhập lại”.
- `SecretRedactor` lọc `sk-`, `AIza`, `GOCSPX`, `Bearer`, `api_key` trước khi ghi audit/ZIP chẩn đoán.
- `Config/schema.json` + sao lưu JSON hỏng trước khi rơi về mặc định.
- Màn Môi trường Linux tự tải danh mục image khi mở; CI build simulator arm64 và tải `lld` cho VDSO.

### Đã kiểm tra / chưa kiểm chứng

- Đã kiểm tra trên CI Linux: build iSH CLI, boot image, `apk add jq`, `gcc hello.c`, `python3 sqlite3`,
  `git clone`, bridge PTY/`/workspace`, round-trip tar.gz. Số đo ở `docs/BENCH-LINUX.md`.
- **Chưa kiểm chứng trên iPhone**: ios_system native, iSH arm64 trong app, UI tải/giải nén image, PTY
  SwiftTerm, snapshot/khôi phục, route.json. CI macOS build sẽ xác nhận biên dịch/link, không xác nhận
  hành vi thiết bị.
- QEMU/TCI Debian arm64 chưa nhúng (L3b).

## 0.2.0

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
