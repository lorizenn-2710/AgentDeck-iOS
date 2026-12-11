# AgentDeck

AgentDeck là ứng dụng SwiftUI cho iPhone và iPad. Ứng dụng tích hợp CPython 3.13, JavaScriptCore, terminal trong Workspace, OpenAI Chat Completions và Gemini REST. Deployment target là iOS 18. Liquid Glass dùng API hệ thống từ iOS 26.

## v0.3.0 — môi trường Linux lai (native + giả lập)

Một terminal, một parser; mỗi lệnh tự chọn nơi chạy:

1. Builtin/runtime đã ký trong IPA → **native**.
2. `ios_system` + framework lệnh trong IPA → **native**.
3. Lệnh cài trong môi trường Linux (Alpine/Debian i386 qua iSH) → **giả lập**.
4. SSH/PC Bridge → **remote** (tùy chọn).

`apt`/`apt-get` trong Terminal thao tác trên môi trường Linux mặc định (shim `apk`), cài xong gõ thẳng
tên lệnh. `which -a` in mọi nơi có lệnh kèm nhãn `[native]`, `[giả lập]`, `[remote]`. Ép bằng
`native <lệnh>` hoặc `emu <lệnh>`; ưu tiên lưu ở `~/.agentdeck/route.json`.

Mỗi mục dưới đây tách rõ **đã kiểm tra** và **chưa kiểm chứng trên iPhone**. Trong app, Hệ thống → **Trạng thái tính năng** hiển thị cùng danh sách này.

| Tính năng | Trạng thái |
|---|---|
| iSH CLI + Alpine image: `apk`, `jq`, `gcc`, Python SQLite, `git clone` | **Đã kiểm tra trên CI Linux** (xem `docs/BENCH-LINUX.md`) |
| Cầu nối iSH trong tiến trình: boot, PTY, input/output, `/workspace` | **Đã kiểm tra trên CI Linux** bằng chính `Sources/Bridge/IshBridge.c` |
| Image `alpine-i386-base` (4,9 MiB) / `alpine-i386-dev` (136 MiB) + SHA-256 | Đã tạo và boot lại trên CI Linux |
| ios_system native (`ls`, `grep`, `tar`, `curl`, `ssh`…) | Build CI macOS; **chưa kiểm chứng trên iPhone** |
| iSH arm64 trong app, Môi trường Linux UI, apt→apk, route.json | Build CI macOS; **chưa kiểm chứng trên iPhone** |
| Bắt crash (signal + MetricKit), xuất ZIP chẩn đoán | Đã kiểm tra tĩnh/CI |
| `tar`/`gzip`/`gunzip` qua CPython, chặn path escape | Đã kiểm tra tĩnh/CI |
| ChatGPT login (OAuth Codex + loopback 1455 → API key) | Chưa kiểm chứng thiết bị |
| Google login | Cần `GOOGLE_OAUTH_CLIENT_SECRET`; Google bắt buộc secret cho installed-app |
| API key OpenAI/Gemini/OpenRouter/DeepSeek/Groq/xAI/Mistral/Ollama + Kiểm tra kết nối | Chưa kiểm chứng thiết bị |
| Python 3.13 SSL/SQLite, pip wheel thuần Python | Chưa kiểm chứng thiết bị |
| apt/gcc/ffmpeg trong môi trường Linux giả lập | Có engine + image; chưa xác nhận trên iPhone |
| apt Debian native, docker | **Không thể trên iOS** — dùng môi trường giả lập hoặc SSH/PC Bridge |
| SSH native | Chưa có trong bản này — dùng Remote Bridge HTTPS |
| `git clone` từ mạng | Không có; `git` chỉ là snapshot cục bộ trong `.agentgit` |

Không còn nút “thành công” giả: khi một tầng không chạy được, app nêu đúng tầng lỗi (Python/pip/TLS/PyPI) hoặc khóa nút và chỉ sang API key/Bridge.

### Đăng nhập Google (bắt buộc cấu hình)

Google từ chối PKCE-only cho client installed-app (`client_secret is missing`). Secret **không được commit** (GitHub secret scanning chặn). Chọn một cách:

1. Thêm repo secret `GOOGLE_OAUTH_CLIENT_SECRET`; workflow truyền vào Info.plist khi build.
2. Hoặc dán secret vào Hệ thống → provider Gemini → Đăng nhập tài khoản → Nâng cao (lưu Keychain).

Nếu thiếu, nút đăng nhập Google bị khóa và app hướng dẫn dùng API key AI Studio.


- **Terminal** có pipe văn bản, input/output redirection, heredoc có delimiter đặt trong dấu nháy, completion, ANSI và clipboard. Lệnh `git` quản lý snapshot Workspace trong `.agentgit`.
- **Agent** có streaming, ảnh từ Photos, Files hoặc clipboard, Stop và Resume. Ảnh JPEG được lưu trong `Documents/AgentDeck/Attachments`. Hỗ trợ ảnh phụ thuộc model. Trong Terminal dùng `codex resume`, `agy resume` hoặc `/resume` trong REPL.
- **Packages** quản lý wheel PyPI, profile Agent và JS plugin. Điền tên plugin trong `enabledTools` của profile để model được phép gọi. Terminal gọi được plugin đã bật bằng tên lệnh.
- **Vault** có editor với số dòng, tìm kiếm và tô màu, chạy Python/JS, chia sẻ văn bản, camera, bản ghi và nhật ký.
- **System** quản lý provider, API key trong Keychain, theme, Extra Keys và chính sách duyệt. Mặc định app hỏi trước thao tác có khả năng thay đổi dữ liệu hoặc chạy mã. Công cụ camera của Agent cần xác nhận trong app đang hoạt động.

```bash
cat << 'EOF' > hello.py
import sys
print(sys.stdin.read().upper())
EOF
echo "hello from AgentDeck" | python3 hello.py
pip install -r requirements.txt
```

Pip hỗ trợ wheel thuần Python từ PyPI, ràng buộc phiên bản, markers và extras qua bộ phân giải pip. File requirements chứa các dòng PEP 508 trong Workspace. C extension cần được nhúng và ký lúc build. Yêu cầu dừng script Python có hiệu lực tại điểm kiểm tra của interpreter. Lời gọi native đang chặn giữ hàng đợi đến khi trả về. Timeout và Cancel của JS trả quyền điều khiển về app, còn evaluation JavaScriptCore giữ chỗ chạy cho đến khi kết thúc.

## Build

Trên macOS dùng Xcode 26 hoặc 27 và XcodeGen.

```bash
brew install xcodegen meson ninja llvm lld
export PATH="$(brew --prefix llvm)/bin:$(brew --prefix lld)/bin:$PATH"
bash scripts/fetch_python_ios.sh
bash scripts/fetch_ios_system.sh
bash scripts/fetch_ish.sh
bash scripts/verify_static.sh
xcodegen generate

# Build iSH cho từng SDK trước khi build app (CI làm tự động):
bash scripts/build_ish_ios.sh iphoneos arm64
bash scripts/build_ish_ios.sh iphonesimulator arm64

# Nếu bỏ qua bước build iSH, app vẫn biên dịch nhưng engine giả lập trả lời
# “chưa có trong bản build” thay vì giả vờ chạy.
```

Khi thư mục dự án là gốc repository GitHub, `.github/workflows/build-ipa.yml` build device và simulator trên `macos-latest` và `xcode-27`. Mỗi job đóng gói `AgentDeck-iOS-unsigned.ipa` và `.sha256`. Để cài lên iPhone, ký app và mọi framework nhúng với cùng team và provisioning profile phù hợp cho app.

Xem [AUDIT.md](AUDIT.md) để biết kết quả kiểm chứng và các bước cần chạy trên thiết bị.
Thiết kế lai chi tiết: [docs/HYBRID-DESIGN.md](docs/HYBRID-DESIGN.md). Số đo CI:
[docs/BENCH-LINUX.md](docs/BENCH-LINUX.md).

Image Linux **không nằm trong IPA**: vào Công cụ → Môi trường Linux → Tạo môi trường để tải
`alpine-i386-base` hoặc `alpine-i386-dev` từ GitHub Release `linux-images-v1` (workflow
`build-linux-images.yml` tạo và đăng kèm SHA-256).

## Remote Host

Remote Host là luồng do người dùng gọi từ Terminal. Trong System, nhập endpoint HTTPS đầy đủ và bearer token. Client gửi JSON `{"argv":["git","status"]}` và nhận `{"stdout":"…","stderr":"","exitCode":0}`.

Server tham chiếu chỉ chạy các cặp argv đã cấu hình trong `Examples/remote-actions.json` và giới hạn thời gian, dung lượng đầu ra. Chạy bằng user thường với chứng chỉ TLS được iPhone tin cậy. Token file có quyền `0600` và chứa ít nhất 32 ký tự chữ hoặc số.

```bash
python3 scripts/remote_bridge.py \
  --bind 127.0.0.1 --port 8443 --workspace /path/to/workspace \
  --actions Examples/remote-actions.json \
  --certificate /path/to/fullchain.pem --private-key /path/to/privkey.pem \
  --token-file /path/to/bridge-token
```

Giữ listener ở loopback nếu dùng reverse proxy. Cấu hình app trỏ tới HTTPS URL mà iPhone có thể truy cập, ví dụ `https://dev.example.org/v1/run`. Trong Terminal gọi `remote git status` hoặc `remote python3 --version`.
