# Kiểm toán AgentDeck-iOS

## Pha 1 · Self-Critique Matrix

| Nhóm | Lỗi trong mã gốc | Cách sửa và ảnh hưởng tới sandbox hoặc dữ liệu | Cần xác minh trên Xcode và thiết bị |
|---|---|---|---|
| CPython | Script fetch chọn stdlib theo kết quả dò tên và có thể rơi về 3.12. Project ký `.so` trong resources. Bridge giữ môi trường toàn process và GIL, thiếu stdin và ngắt. Installer bỏ qua lỗi dependency và tin đường dẫn `RECORD` khi gỡ. | Ghim BeeWare/pip bằng SHA-256. Tách stdlib theo slice và dùng framework, marker `.fwork`/`.origin`. Cấu hình PyConfig và CA, quản lý GIL theo lần gọi, ngắt theo job, restore stream/CWD/env và stage giao dịch package. Native extensions được ký lúc build. | Ký ARM64, import TLS/SQLite/zlib/asyncio, chạy loop và ngắt rồi thử lệnh kế tiếp. Lời gọi C đang chặn có thể giữ hàng đợi đến khi trả về. |
| Agent | Runtime đợi cả response, cắt lịch sử xuống văn bản, gửi Gemini key qua URL và mất tool turns khi app kết thúc. Registry chấp nhận tool ngoài quyền của profile. | SSE có Stop, retry có backoff và jitter, header cho key, ảnh lưu ngoài JSON. Checkpoint giữ toàn bộ frame theo provider và trạng thái của mỗi tool call. Phiên khôi phục đánh dấu kết quả chưa rõ và chặn gọi lại cùng arguments. Registry kiểm quyền và hỏi duyệt theo chính sách. | API và model vision trực tiếp, ngắt request, 429/503, mất mạng, hết thời gian nền và force-quit ở các biên checkpoint. |
| Shell và Git | Parser tách toán tử theo chuỗi, bỏ pipe vào Python, có thể lưu credential và xóa đích trước khi sao chép. Git báo thành công khi I/O lỗi và ghi đè thay đổi lúc checkout. | Lexer, heredoc, stdin, completion, ANSI và clipboard. Xác thực đường dẫn workspace, lọc credential. Bridge HTTPS dùng Keychain, chỉ từ Terminal, thực thi argv đã cấu hình trên Linux. Checkout kiểm cây làm việc và rollback nếu một bước I/O trả lỗi. | Phím cứng, paste, bridge từ iPhone và recovery khi app kết thúc giữa checkout nhiều tệp. |
| UI | Root có sáu tab. Màu cứng, thiếu diff và code actions. Vault có thể mở tệp đọc lỗi thành văn bản trống. | Năm tab, camera trong Vault, theme và macro qua AppStorage, MarkdownUI, diff, editor TextKit và tìm kiếm native. So sánh nội dung trước khi ghi đè. | Layout iPhone/iPad, Dynamic Type, VoiceOver, shortcut lúc editor có focus và overlay camera. |
| CI | Bundle ID được chèn trực tiếp vào shell, workflow chỉ kiểm thư mục và app icon trống. Plist bật ATS ngoại lệ toàn cục. | Validate bundle ID qua env, kiểm Mach-O và đường dẫn loader, đối chiếu checksum IPA, thêm icon và thu hẹp ATS. Workflow build riêng Xcode 26/27, giữ capability mặc định. | Build và link bằng Apple SDK, chạy workflow từ root repo, ký và cài với đúng team/provisioning profile. |

## Pha 2 · Kiểm chứng trên Ubuntu

- Xác minh SHA-256 của archive BeeWare 3.13-b18 và wheel pip 26.0.1. Đọc Mach-O của extension từ ba cấu hình ARM64 device, ARM64 simulator và x86_64 simulator. `_ssl` liên kết Python và libSystem. `_sqlite3` dùng thêm SQLite hệ thống. Archive không cần OpenSSL.framework rời.
- Swift 6.1.3 parse 31 tệp Swift trong Sources. Typecheck Foundation core. Kiểm tra bổ sung logic Agent/Terminal/Git dùng khai báo thay thế cho SDK Apple.
- Clang 17 kiểm cú pháp Objective-C với GNUstep Foundation và CPython headers trên host. Workflow dùng iPhoneOS SDK và headers BeeWare.
- Kiểm Bash, ShellCheck, Python AST gồm snippet nhúng, plist, JSON và YAML. Kiểm CA bundle và chạy host smoke test cho SQLite, TLS context, asyncio, zipfile, stdin và khôi phục biến môi trường.
- Swift fixture kiểm quote/heredoc, ghép OpenAI tool arguments, giữ Gemini `thoughtSignature` và ghi/đọc checkpoint. Thử cài và gỡ `idna` từ `requirements.txt` với ràng buộc `idna>=3.10,<4`. Bridge HTTPS loopback trả 401 với token sai, 403 với action ngoài danh sách, 200 với action hợp lệ.
- Build, link, render SwiftUI, ký và chạy trên iPhone cần môi trường Apple. IPA/SHA-256 sẽ do workflow tạo.

### Checklist trên iPhone

| Mục | Thao tác | Kết quả cần thấy |
|---|---|---|
| Python | Import `ssl`, `sqlite3`, `urllib.request`, `zipfile`, `asyncio`. Thử HTTPS, chạy `while True: pass`, bấm CTRL+C rồi chạy `print(123)`. | Import và TLS thành công. Loop dừng với mã 130. Lệnh sau chạy được. |
| Agent | Dán và chọn ảnh từ Photos và Files với OpenAI/Gemini. Dừng khi đang stream và khi tool đang chạy. Bỏ mạng hoặc force-quit rồi Resume. | SSE cập nhật dần. Stop hủy request. Checkpoint giữ đúng tool IDs, thought signatures và trạng thái chưa rõ của thao tác đang chạy. |
| Quyền | Từ chối xóa, ghi đè, POST và camera. Sửa cùng tệp từ Vault và tool. | Thao tác bị từ chối không tạo tác dụng phụ. Vault báo thay đổi đồng thời. Diff hiển thị đủ ngữ cảnh. |
| UI và ký | Kiểm tab, phím hardware, theme, macro, editor, camera. Chạy hai job Xcode, kiểm IPA qua SHA-256 rồi ký cài bằng Personal Team. | Không có More. Tùy chỉnh tồn tại sau khi khởi động lại. App và frameworks có chữ ký phù hợp. |

### File đã sửa

- Gốc và build — `.gitignore`, `README.md`, `project.yml`, `.github/workflows/build-ipa.yml`, `scripts/fetch_python_ios.sh`.
- Resources — `Resources/Info.plist`, `Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`.
- App — `Sources/App/AgentDeckApp.swift`, `Sources/App/AppContainer.swift`, `Sources/App/RootTabView.swift`.
- Bridge và model — `Sources/Bridge/PythonBridge.h`, `Sources/Bridge/PythonBridge.m`, `Sources/Models/AgentModels.swift`.
- Services — `Sources/Services/AgentRuntime.swift`, `Sources/Services/BlackoutCameraService.swift`, `Sources/Services/JavaScriptPluginRuntime.swift`, `Sources/Services/KeychainStore.swift`, `Sources/Services/LocalGitService.swift`, `Sources/Services/PythonRuntimeService.swift`, `Sources/Services/TermuxShellEngine.swift`, `Sources/Services/ToolRegistry.swift`, `Sources/Services/WorkspaceStore.swift`.
- Views — `Sources/Views/AgentConsoleView.swift`, `Sources/Views/AgentsPluginsView.swift`, `Sources/Views/BlackoutCameraView.swift`, `Sources/Views/SystemSettingsView.swift`, `Sources/Views/TerminalView.swift`, `Sources/Views/WorkspaceVaultView.swift`.

### File đã thêm

- Báo cáo và ví dụ — `AUDIT.md`, `Examples/remote-actions.json`.
- Resources — `Resources/cacert.pem`, `Resources/agentdeck_python.py`, `Resources/agentdeck_packages.py`, `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png`.
- Services — `Sources/Services/AgentApproval.swift`, `Sources/Services/AgentStreaming.swift`, `Sources/Services/RemoteHostBridge.swift`, `Sources/Services/ShellSyntax.swift`.
- Views — `Sources/Views/CodePresentation.swift`, `Sources/Views/DeckAppearance.swift`, `Sources/Views/DeckMarkdown.swift`, `Sources/Views/VaultCodeEditor.swift`.
- Scripts — `scripts/embed_python_ios.sh`, `scripts/remote_bridge.py`, `scripts/verify_bundle.py`, `scripts/verify_protocols.swift`, `scripts/verify_static.py`, `scripts/verify_static.sh`.

Nguồn kỹ thuật [CPython iOS](https://docs.python.org/3.13/using/ios.html), [BeeWare 3.13-b18](https://github.com/beeware/Python-Apple-support/releases/tag/3.13-b18), [OpenAI Chat Completions](https://developers.openai.com/api/reference/resources/chat), [Gemini thought signatures](https://ai.google.dev/gemini-api/docs/thought-signatures), [XcodeGen Project Spec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md), [GitHub Xcode 27 runner](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md).
