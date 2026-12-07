# LỘ TRÌNH KIẾN TRÚC SUPER-APP MODULAR OS CHO iOS 27 (`AgentDeck Platform`)

Tài liệu nghiên cứu kiến trúc mở rộng dài hạn cho `AgentDeck-iOS`: kết hợp **Termux CLI (CPython 3.13 + WASI + SSH)** + **AI Agents (`codex` / `agy`)** + **IPA Signer (kiểu ESign/Feather)** + **File & Binary Lab (kiểu Filza)** + **Camera & Hardware Lab** trong một ứng dụng duy nhất có thể ký và cài trên **iOS 27 chưa jailbreak**.

---

## 1. Kiến trúc giao diện chịu tải nhiều chức năng (không vỡ UI)

Thay vì nhồi 8–10 tab lên thanh đáy (iOS tự gom vào `"More ..."` rất xấu), toàn bộ hệ thống dùng kiến trúc **5 Tab Cố Định + Workbench Mini-Apps + Command Palette (`Cmd+K`)**:

1. **Terminal** (`SwiftTerm` VT100/Xterm thật):
   - Chạy shell cục bộ, CPython 3.13, WASI `.wasm`, SSH tương tác, REPL `codex>` / `agy>`, thanh Extra Keys gắn sát bàn phím cho phép người dùng tự cấu hình.
2. **Agent** (AI Workspace đa phương thức):
   - Chat + Streaming SSE + dán/chụp **ảnh & văn bản** + Voice-to-Prompt + Markdown/Syntax Highlight + Diff Viewer xanh/đỏ + nút `Copy` / `Run` 1 chạm + Approval Gate.
3. **Workbench** (Trung tâm Module / Mini-Apps — mở rộng vô hạn không rối tab):
   - Người dùng bật/tắt hoặc ghim các module cần dùng:
     - **IPA Signer** *(kiểu ESign / Feather)*
     - **Camera Lab** *(Blackout Cam + AI Vision + Offline OCR + QR/Doc Scanner + Motion/Timelapse)*
     - **Package & OTA Store** *(`pip`, WASI `.wasm`, AI Agents, JS Plugins, CLI self-update)*
     - **SSH / Remote Hosts** *(`Citadel` SSH + SFTP tới VPS/PC Linux)*
4. **Files** *(kiểu Filza trong phạm vi Sandbox + iOS Files)*:
   - Cây thư mục, Code Editor có số dòng & Run trực tiếp, Binary Plist Editor, SQLite Viewer, Hex Viewer/Patcher, Mach-O Inspector, Archive (`.ipa`/`.zip`/`.tar.gz`/`.deb`), Wi-Fi HTTP/WebDAV File Server.
5. **System**:
   - Providers & Keychain, Certificates (`.p12`/`.mobileprovision`), Theme Engine (5+ theme, font, cỡ chữ, kính mờ iOS 27), Custom Shortcuts, Backup/Restore, Diagnostics.

---

## 2. Phân tích khả thi & Cơ chế thật trên iOS 27 chưa jailbreak

### A. Module kiểu `ESign` / `Feather` (Ký `.ipa`, tiêm `.dylib`, tự cài trên iPhone)
- **Khả thi 100% trên iOS 27 chưa jailbreak.**
- **Stack chuẩn đã xác minh:**
  - **`khcrysalis/Zsign-Package`** (Swift Package bọc lõi C++ `zsign`, đang dùng trong Feather v2): đọc `.p12` + `.mobileprovision`, giải nén `.ipa`, sửa `CFBundleDisplayName` / `CFBundleIdentifier` / `MinimumOSVersion` / `UIFileSharingEnabled`, tiêm `.dylib` / `.deb` (`LC_LOAD_DYLIB`), ký lại toàn bộ Mach-O + `_CodeSignature/CodeResources`, đóng gói `.ipa`.
  - **Tự cài trực tiếp (Self-OTA):** Mở HTTP/HTTPS server cục bộ trong app (dùng wildcard loopback TLS như `*.backloop.dev` giống Feather) phát manifest `itms-services://?action=download-manifest&url=...` để iOS cài thẳng app vừa ký.
  - **Expose ra CLI cho AI Agent:** `esign sign input.ipa --cert main.p12 --bundle-id com.custom.app --inject menu.dylib --install`.
- **Giới hạn thật:** Cần có chứng chỉ `.p12` + `.mobileprovision` hợp lệ; app không thể tự sinh chứng chỉ Apple hợp lệ từ hư không.

### B. Module kiểu `Filza` (Quản lý file & phân tích nhị phân)
- **Làm được rất sâu:**
  - Duyệt/chỉnh sửa toàn bộ Workspace và thư mục được người dùng cấp quyền qua **iOS Files (`UIDocumentPicker` + Security-Scoped Bookmarks)**.
  - **Binary/XML Plist Editor** (`PropertyListSerialization`), **SQLite Inspector**, **JSON/YAML Tree Editor**, **Hex Viewer/Editor**, **Mach-O / IPA Inspector** (xem load commands, frameworks, entitlements, SHA-256 viết bằng Python 3.13/Swift).
  - **Wi-Fi File Server (HTTP/WebDAV)** để kéo thả `.ipa`/script từ máy tính vào iPhone qua trình duyệt cùng mạng Wi-Fi.
- **Giới hạn cứng iOS 27 chưa jailbreak:** Không đọc/ghi trực tiếp `/var/mobile/Containers/` của ứng dụng khác như Filza trên máy jailbreak/TrollStore (trừ app bật `UIFileSharingEnabled` hoặc mở qua Files).

### C. Cơ chế CLI chuẩn nhất & Tự Update OTA không cần build lại `.ipa`
iOS 27 chặn tải binary ARM64 (`.dylib`/Mach-O) từ mạng về thực thi (`W^X` + Code Signing). Để hệ thống **tự update tính năng & công cụ mới liên tục mà không phải build/ký lại `.ipa`**, tách rõ **2 tầng**:

1. **Lõi Native cố định trong `.ipa` (~110–170 MB, hiếm khi phải build lại):**
   - `SwiftTerm` (VT100/Xterm) + `CPython 3.13` (`Python.xcframework` + `cacert.pem`) + `WasmKit` (pure-Swift WebAssembly/WASI interpreter, 0 JIT) + `ios_system` (Unix C tools + `libgit2`) + `Citadel` (SSH/SFTP) + `Zsign-Package` + `AVFoundation`/`Vision` Camera Engine.
2. **Lớp Công cụ & AI tự Update OTA trong 2 giây (`agentdeck update`):**
   - **Tầng Python Packages (`Documents/AgentDeck/lib/python3`):** Toàn bộ CLI mở rộng (`ipa-tool`, `plist-cli`, `codex-helpers`, `agy-helpers`, scrapers, automation) là gói Python 3.13 → tự tải bản mới từ GitHub/PyPI qua HTTPS + kiểm tra SHA-256 + `importlib.invalidate_caches()`.
   - **Tầng WebAssembly WASI (`swiftwasm/WasmKit`, 0 JIT):** Chạy các công cụ viết bằng **Rust / C / Zig** biên dịch sang `.wasm` tải OTA từ mạng (`jq.wasm`, `rg.wasm`, `sqlite.wasm`, công cụ nén/mã hóa…) mà hoàn toàn hợp lệ với sandbox iOS 27.
   - **Tầng Registry OTA (JSON):** Tự cập nhật danh sách model AI mới nhất (`gpt-5.x`, `gemini-3.x`, `claude-4.x`), provider templates, JS plugins, và Theme UI mới.
   - **Tầng Hybrid SSH (`Citadel`):** Mọi tác vụ vượt sandbox iOS (`docker`, `gcc`, `apt`, `node 22`) chuyển thẳng sang VPS/PC Linux cá nhân ngay trên cùng giao diện Terminal & cấp tool `ssh_exec` cho `codex`/`agy`.

### D. Tích hợp Camera & Phần cứng iPhone đa chế độ (liên kết trực tiếp với AI Agent)
- **Blackout Cam:** OLED thuần đen `#000000` + hạ `windowScene.screen.brightness = 0.0` + cảm biến tiệm cận tắt phần cứng màn hình + nút âm lượng `.onCameraCaptureEvent` + HEVC 4K/60fps.
- **AI Vision Camera + Offline OCR (`Vision.framework`):**
  - Quét màn hình code, tài liệu, hóa đơn → chạy **`VNRecognizeTextRequest`** offline trên Apple Neural Engine (0 MB dung lượng thêm, siêu nhanh) hoặc gửi ảnh trực tiếp cho `codex`/`agy` để debug/trích xuất dữ liệu.
- **QR / Barcode / Document Scanner (`VisionKit`):**
  - Quét QR nhập nhanh API Key, SSH config, link cài `.ipa` hoặc `pkg install-url`.
- **Voice-to-Agent (`Speech.framework`):**
  - Ra lệnh giọng nói gọi trực tiếp `codex`, `agy`, hoặc `cam rec --blackout`.
- **Smart Capture:** Motion-triggered capture (phát hiện chuyển động theo frame), Timelapse, và kích hoạt qua **Action Button / Apple Shortcuts (`AppIntents`)**.

---

## 3. Lộ trình triển khai theo 4 giai đoạn (tránh ôm đồm vỡ build)

1. **Giai đoạn 1 (Hiện tại — Nền tảng vững):** CPython 3.13 + `cacert.pem` + `pip` + `codex` & `agy` (SSE Streaming + Vision dán ảnh + Approval + Diff) + UI 5 tab đẹp + sửa 7 lỗi mô phỏng đã phát hiện.
2. **Giai đoạn 2 (Terminal & OTA Pro):** Tích hợp `SwiftTerm` (VT100 thật) + `Citadel` (SSH/SFTP) + `WasmKit` (chạy tool `.wasm` WASI OTA) + lệnh `agentdeck update`.
3. **Giai đoạn 3 (Filza Lab & Camera AI):** Bổ sung Hex/Binary Plist/SQLite/Mach-O Inspector, Wi-Fi File Server, Offline OCR (`Vision.framework`), QR Scanner, Voice-to-Agent.
4. **Giai đoạn 4 (ESign / Feather Module):** Tích hợp `khcrysalis/Zsign-Package` + Local HTTPS OTA installer (`itms-services://`) + lệnh CLI `esign` cho AI Agent.
