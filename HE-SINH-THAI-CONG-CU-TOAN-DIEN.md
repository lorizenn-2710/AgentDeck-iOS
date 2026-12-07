# HỆ SINH THÁI CÔNG CỤ TOÀN DIỆN CHO `AgentDeck-iOS` (iOS 27 DEV STUDIO + FILZA + WEB + CLANG + AUDIO)

Tài liệu nghiên cứu chi tiết toàn bộ các công cụ có thể tích hợp vào một ứng dụng iOS 27 duy nhất (ký được bằng Apple ID miễn phí hoặc chứng chỉ `.p12`), phân tách rõ **chạy 100% offline trên iPhone** vs **chạy qua WASI/OTA** vs **đẩy qua Remote SSH/Cloud**.

---

## 1. Ghi âm nền (Audio Recorder — Chạy được KỂ CẢ KHI KHÓA MÀN HÌNH!)

Khác với Camera (iOS ngắt `AVCaptureSession` khi khóa máy), **ghi âm chạy nền khi khóa màn hình được Apple hỗ trợ chính thức 100% trên iOS 27 chưa jailbreak**:
- **Cấu hình bắt buộc:** Thêm `UIBackgroundModes: ["audio"]` vào `Info.plist` + kích hoạt `AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetooth])` trước khi gọi `AVAudioRecorder.record()`.
- **Tính năng tích hợp sâu với AI Agent:**
  - Ghi âm `.m4a` (AAC) / `.wav` liên tục khi khóa máy, tự xử lý ngắt cuộc gọi (`AVAudioSession.interruptionNotification`) để chốt file không hỏng.
  - **Chuyển giọng thành chữ offline (`Speech.framework`):** Nhận diện giọng nói trên máy không tốn dung lượng thêm.
  - **AI Meeting / Voice Agent:** Đưa bản ghi âm/transcript thẳng vào `codex` hoặc `agy` để tóm tắt, rút gọn đầu việc, tạo file Markdown trong Workspace, hoặc điều khiển lệnh bằng giọng nói.
  - Expose CLI: `rec start [--wav|--m4a]`, `rec stop`, `rec list`, `rec transcribe <file>`.

---

## 2. Web Studio (HTML / CSS / JS / TypeScript / React — Tạo Web & Chạy Thử Trên Trình Duyệt)

Chạy mượt 100% trên iOS 27 (0 vi phạm sandbox, ~5 MB):
1. **Live Web Preview + Mini DevTools trong app (`WKWebView`):**
   - Mở trực tiếp bất kỳ `index.html` nào trong Workspace, tự reload khi bạn hoặc `codex`/`agy` sửa file.
   - Bắt trọn `console.log`, `console.warn`, `console.error`, lỗi JS runtime qua `WKScriptMessageHandler` và hiển thị bảng Console + Network ngay dưới khung web.
2. **Local HTTP Dev Server mở bằng Safari & thiết bị cùng Wi-Fi:**
   - Chạy server tại `http://127.0.0.1:8080` và `http://<IP-iPhone>:8080` bằng Swift `NWListener` (`Network.framework`) hoặc Python `python3 -m http.server 8080` / **Flask** / **FastAPI** (pure-Python!).
   - Bạn có thể tạo web tĩnh hoặc web backend Python rồi bấm nút **Open in Safari** kiểm tra thực tế ngay trên trình duyệt iPhone!
3. **Biên dịch TypeScript / JSX & cài thư viện Web dùng offline:**
   - Chạy `typescript.js` / `sucrase` trong `JavaScriptCore`/`WKWebView` để biên dịch `.ts`/`.tsx` ngay trên máy.
   - Công cụ `web-pkg install <pkg>` tải bundle ESM/CSS (`tailwindcss`, `react`, `vue`, `alpinejs`, `htmx`, `three`, `chart.js`) từ `esm.sh` / `jsdelivr` vào `vendor/` để code web **offline hoàn toàn**.

---

## 3. Biên dịch & Chạy Đa Ngôn Ngữ (C / C++ / Clang / Python / Lua / SQL / WASI)

| Ngôn ngữ / Công cụ | Cách chạy trên iOS 27 chưa jailbreak | Hỗ trợ cài thư viện | Dung lượng ước tính |
|---|---|---|---|
| **Python 3.13** | Native ARM64 (`BeeWare Python.xcframework`) | **`pip` tải PyPI** (`py3-none-any.whl`); gói C-ext nặng (`numpy`, `pillow`) đóng sẵn lúc build CI nếu cần bản Pro | ~55–70 MB |
| **HTML / CSS / JS / TS** | `WKWebView` (WebKit Nitro) + `JavaScriptCore` | `web-pkg` tải ESM/CDN vào `vendor/` dùng offline | ~2–5 MB |
| **C / C++ (`clang` / `clang++`)** | Biên dịch mã C/C++ sang **WebAssembly (`wasm32-wasi`)** rồi chạy trong **`swiftwasm/WasmKit`** (0 JIT, đúng chuẩn `a-Shell`) | Header chuẩn `wasi-libc` + thư viện C header-only / `.a` biên dịch sang `wasm32` | **Bản gắn sẵn:** ~200–280 MB (`holzschu/llvm-project`) hoặc **tải OTA `clang.wasm`** (~40–60 MB) sau khi cài app |
| **Lua 5.4** | Nhúng trực tiếp mã nguồn C của Lua | Module `.lua` thuần | ~0,5 MB |
| **SQL / SQLite** | `libsqlite3` có sẵn trong iOS + Python `sqlite3` | N/A | 0 MB |
| **Rust / Go (TinyGo) / Zig / PHP / Ruby** | Chạy file `.wasm` biên dịch sẵn trong **`WasmKit` (WASI)** | Tải module `.wasm` OTA qua `wasm-pkg` | ~3 MB cho `WasmKit` |
| **Biên dịch native ARM64/x86 (`Swift`, `Cargo`, `Docker`, `GCC`, `Node 22`)** | **Giới hạn cứng iOS W^X:** đẩy 1 chạm qua **SSH (`Citadel`)** tới VPS/PC Linux hoặc **GitHub Actions Runner** | Đầy đủ `apt`/`npm`/`cargo` trên host từ xa | ~4 MB cho `Citadel` |

---

## 4. Trình Soạn Thảo & Trình Đọc Mọi Định Dạng File (Chuẩn Filza + VS Code Mobile)

### A. Code Editor chuyên nghiệp (thay hoàn toàn `TextEditor` mặc định)
- **Phương án 1 — Native Swift siêu mượt 120Hz:** **`simonbs/Runestone`** (SPM, dùng **Tree-sitter** highlight chuẩn 40+ ngôn ngữ: Python, C, C++, Swift, JS, TS, HTML, CSS, JSON, YAML, Bash, SQL, Lua, Rust, Go, Markdown; đánh số dòng, tìm & thay thế Regex, tự đóng ngoặc, mở file 100.000 dòng không giật).
- **Phương án 2 — Kiểu VS Code (`CodeMirror 6` offline trong `WKWebView`):** Thêm Emmet cho HTML/CSS, multi-cursor, Side-by-Side Diff Viewer (~5 MB).
- **Nút Run thông minh theo đuôi file:** `.py` → CPython 3.13, `.html` → Live Web Preview / Safari, `.c`/`.cpp` → `clang` WASI + chạy, `.js`/`.ts` → JS Engine, `.sql` → SQLite, `.md` → Markdown/KaTeX Preview.

### B. Universal File Inspector (kiểu Filza — đọc & xử lý gần như mọi định dạng)
- **Binary & XML `.plist` Editor:** Sửa trực tiếp `Info.plist`, `.mobileprovision` dạng cây Key/Value.
- **SQLite Database Browser:** Xem bảng, lọc dữ liệu, chạy SQL, xuất CSV/JSON.
- **Hex Viewer & Byte Patcher:** Xem offset, tìm chuỗi Hex/ASCII (AOB), sửa từng byte, tính SHA-256 / MD5 / CRC32.
- **Archive & Package Inspector:** Đọc/giải nén/đóng gói `.ipa`, `.zip`, `.tar.gz`, `.deb`, kiểm tra Mach-O headers/frameworks/entitlements.
- **Apple `QuickLook` (`QLPreviewController` — 0 MB):** Đọc mượt **PDF, DOCX, XLSX, PPTX, Keynote, ảnh RAW/HEIC/PNG/SVG, Audio, Video, mô hình 3D USDZ**.
- **Wi-Fi File Server (HTTP/WebDAV):** Kéo thả file giữa máy tính và iPhone qua trình duyệt cùng Wi-Fi không cần dây.

---

## 5. Mô hình Dung Lượng Đề Xuất (Tối ưu cài nhanh + mở rộng vô hạn)

Để `.ipa` **cài nhanh bằng Apple ID miễn phí (không bị lỗi timeout trên Sideloadly/SideStore)** mà vẫn **đủ mọi công cụ kể trên**, nên chia làm **2 tầng**:

1. **Lõi `.ipa` cài đặt (~120–170 MB):**
   - `SwiftTerm` + `CPython 3.13` (`cacert.pem` + `pip`) + `WasmKit` (WASI) + `Runestone` (Code Editor) + `Citadel` (SSH) + `Zsign-Package` (ESign) + `Web Studio` (`WKWebView` + Local HTTP Server) + `Audio Recorder` (nền khi khóa máy) + `Blackout/Vision Camera` + `QuickLook` + `codex`/`agy`.
2. **Gói tải OTA ngay trong app sau khi cài (không làm nặng `.ipa` gốc, tự update được):**
   - Gói **C/C++ Compiler (`clang.wasm` + `wasi-libc`)**: ~50–120 MB (bấm 1 nút tải trong Workbench khi cần code C/C++).
   - Gói **Thư viện Python (`pip`)**, **Thư viện Web (`web-pkg`)**, **WASI CLI tools (`jq.wasm`, `rg.wasm`, `sqlite.wasm`)**, **AI Agents & Themes**.
   - *(Tùy chọn nâng cao)* **Local LLM GGUF** tải riêng trong app nếu muốn chạy AI offline hoàn toàn.
