# PROMPT GIAO VIỆC PHÂN TÍCH, TỰ PHẢN BIỆN & NÂNG CẤP PRODUCTION — `AgentDeck-iOS` (iOS 27)

> Sao chép toàn bộ nội dung từ mục **BẮT ĐẦU PROMPT** trở xuống để giao cho AI khác (Claude / Codex / Gemini Pro / Agent khác) đang mở workspace `AgentDeck-iOS`.

---

## BẮT ĐẦU PROMPT

Bạn là **Principal iOS Systems Architect & Staff SwiftUI Designer**. Nhiệm vụ của bạn là **kiểm toán (audit), tự phản biện khắt khe từng tính năng, sửa triệt để toàn bộ lỗ hổng logic/build/runtime, và nâng cấp giao diện lên chuẩn production iOS 27** cho dự án `AgentDeck-iOS` nằm tại thư mục `AgentDeck-iOS/`.

### 0. Nguyên tắc bắt buộc (KHÔNG ĐƯỢC VI PHẠM)
1. **Đọc mã nguồn thật trước khi kết luận:** Đọc toàn bộ các file trong `AgentDeck-iOS/` trước khi đề xuất hoặc sửa. Không suy đoán, không giữ nguyên code lỗi, không để `TODO`/`FIXME`/stub.
2. **Tự phản biện bắt buộc cho TỪNG chức năng (Self-Critique Loop):** Trước khi viết code cho mỗi module, bạn phải tự trả lời 4 câu hỏi và ghi rõ vào bảng kiểm:
   - *(a) Chức năng này có thể fail hoặc crash ở tình huống nào trên iOS 27 thật?*
   - *(b) Có vi phạm sandbox / Code Signing / W^X / entitlement của Apple ID miễn phí không?*
   - *(c) Có biên dịch sạch 0 lỗi trên Xcode 26/27 + `macos-latest` GitHub Actions không?*
   - *(d) Nếu chạy liên tục 15–30 phút (AI Agent gọi nhiều bước, rớt mạng, chuyển app nền, script treo), trạng thái có được bảo toàn an toàn không?*
3. **Trung thực về kiểm chứng:** Phân tách rõ điều đã kiểm chứng bằng công cụ/trình biên dịch vs điều cần kiểm trên macOS/iPhone thật. Không bao giờ đánh dấu "đã chạy trên iOS" nếu chưa chạy.

---

### 1. BẮT BUỘC PHÂN TÍCH & GIẢI QUYẾT 5 NHÓM VẤN ĐỀ KHÓ HIỆN TẠI

#### Nhóm 1 — CPython 3.13 Nhúng (`scripts/fetch_python_ios.sh`, `project.yml`, `PythonBridge.m`, `PythonRuntimeService.swift`)
Phân tích và sửa dứt điểm các rủi ro build/runtime sau:
1. **Bố cục BeeWare `Python-3.13-iOS-support` (PEP 730/738):** Kiểm tra chính xác cấu trúc tarball thật của BeeWare (`Python.xcframework`, `python-stdlib`, `lib-dynload`, các framework phụ như OpenSSL/libffi/xz/bzip2 nếu có, và cơ chế `.fwork` trên iOS). Đảm bảo `import ssl`, `import sqlite3`, `import json`, `import urllib.request`, `import zipfile`, `import asyncio` không bị `ImportError` hay crash code-sign trên iPhone thật.
2. **TLS / SSL Root Certificates (`cacert.pem`):** Tải và nhúng Mozilla CA bundle (`cacert.pem` từ `certifi`/curl.se) vào `Resources/` trong bước CI/bootstrap và trỏ `SSL_CERT_FILE` chính xác để `urllib`/`requests` trong Python không dính `SSL: CERTIFICATE_VERIFY_FAILED` trên iOS.
3. **Ngắt script treo (`Ctrl+C` / Timeout):** Hiện tại `pyQueue` chạy tuần tự và không thể dừng script vòng lặp vô hạn (`while True:`). Thiết kế cơ chế **Interrupt / Cancel** an toàn (dùng `PyErr_SetInterrupt()` hoặc `PyThreadState_SetAsyncExc` + nút `CTRL+C` ngay trên thanh Extra Keys của Terminal) để người dùng dừng script ngay lập tức mà không treo app.
4. **Nâng cấp `pip`:** Bổ sung `pip install -r requirements.txt`, kiểm tra tương thích version constraint (`>=`, `<`, `~=`), xử lý `importlib.invalidate_caches()` sau khi cài/gỡ gói để import dùng được ngay không cần restart app, và thông báo rõ ràng khi gặp gói cần C-extension không có wheel pure-Python.

#### Nhóm 2 — AI Agent Runtime Chuẩn Production (`AgentRuntime.swift`, `ToolRegistry.swift`, `AgentModels.swift`)
Thiết kế lại engine cho **`codex` (ChatGPT / OpenAI)** và **`agy` / `gemini` (Google Gemini Native REST)** đạt độ ổn định chạy liên tục:
1. **Streaming SSE thật + Nút Stop/Cancel:** Hỗ trợ Server-Sent Events streaming token-by-token cho cả OpenAI (`/chat/completions` với `stream: true`, gộp chuẩn `delta.tool_calls`) lẫn Gemini (`:streamGenerateContent?alt=sse`) kèm `Task` cancellation thật sự (hủy request đang chạy ngay khi bấm Stop).
2. **Đa phương thức — Dán & Gửi Ảnh + Văn bản (Multimodal Vision):**
   - Mở rộng `ChatMessage` hỗ trợ `attachments` (ảnh PNG/JPEG nén tối ưu + file đính kèm), lưu file ảnh cục bộ trong `Documents/AgentDeck/Attachments/` (không nhồi raw base64 vào JSON session làm phình RAM).
   - Hỗ trợ **dán ảnh trực tiếp từ Clipboard (`UIPasteboard.general.image`)**, chọn từ **Thư viện Ảnh (`PhotosPicker`)**, chụp nhanh, hoặc chọn file từ **iOS Files**; gửi đúng định dạng vision cho cả OpenAI (`image_url` data URI) và Gemini (`inlineData`).
3. **Chạy ổn định liên tục không đứt gãy & Tự phục hồi:**
   - Dùng `UIApplication.shared.beginBackgroundTask` để gia hạn thời gian chạy vòng lặp Agent khi người dùng tạm chuyển sang app khác.
   - **Per-step checkpointing:** Lưu toàn bộ tool call + kết quả xuống disk sau *mỗi* bước (không chờ hết lượt); nếu mạng chập chờn hoặc HTTP 429/502/503/timeout, thực hiện retry với exponential backoff + jitter (tối đa 3 lần) và bảo toàn nguyên lịch sử tool turns (`functionCall`/`functionResponse` cho Gemini, `tool_calls`/`tool` cho OpenAI — giữ nguyên `thoughtSignature` nếu model Gemini trả về).
4. **Cơ chế an toàn & Diff Preview:**
   - Thêm chế độ **Approval Policy** (`Auto` / `Ask on Destructive`) cho `rm`, `delete_file`, `edit_file`, `http_request` POST/DELETE, `start_blackout_recording`.
   - Khi `edit_file` thực thi, sinh bản **Unified Diff** rõ ràng (thêm/xóa dòng nào) hiển thị trực quan trong thẻ Tool Call.

#### Nhóm 3 — Termux Shell & Bộ Công Cụ Đầy Đủ (`TermuxShellEngine.swift`, `LocalGitService.swift`)
Nâng cấp để dùng mượt như Termux thật:
1. **Parser shell hoàn chỉnh hơn:** Hỗ trợ heredoc (`cat << 'EOF' > script.py`), input redirection (`< file`), quote escaping phức tạp, và **Tab Auto-Completion** cho tên lệnh + đường dẫn file/thư mục ngay trên thanh Extra Keys.
2. **Render màu ANSI thật:** Parse chuỗi ANSI escape (`\u001b[...m`) sang `AttributedString` có màu chuẩn trong Terminal (hiển thị đẹp output từ Python `rich`, `git diff`, `ls`, `codex`, `agy`).
3. **Công cụ lập trình bổ sung:** `rg`-style recursive grep có màu, `tree -L N`, `stat`, `du -sh`, `hexdump`, `python3` hỗ trợ đọc `stdin` từ pipe (`echo "abc" | python3 -c "import sys; print(sys.stdin.read().upper())"`), và **Remote Bridge / SSH-over-HTTP Connector** (tùy chọn kết nối tới máy Linux/VPS của người dùng qua token bảo mật lưu Keychain để chạy lệnh native ngoài sandbox iOS khi cần).
4. **Sao chép & Dán chuẩn mực:** Cho phép chọn/sao chép từng block output hoặc từng dòng lệnh chỉ bằng 1 chạm / long-press menu (`Copy Command`, `Copy Output`, `Copy All`), nút `Paste Text` & `Paste Image` rõ ràng.

#### Nhóm 4 — Thiết Kế Lại Giao Diện Đẹp Chuẩn iOS 27 (UX/UI Overhaul)
Sửa triệt để tình trạng giao diện sơ sài hiện tại:
1. **Cấu trúc điều hướng chuẩn iOS (tối đa 5 tab — KHÔNG để iOS tự gom vào tab "More ..."):**
   - Gom gọn thành **5 tab tối ưu**:
     1. **Terminal** (Termux workspace chính + Quick switcher mở REPL `codex>` / `agy>`)
     2. **Agent** (Chat Multimodal cho Codex/AGY + Tool cards + Diff + Copy code 1 chạm)
     3. **Packages** (PyPI `pip`, JS Plugins, AI Agent profiles & Catalog)
     4. **Vault** (Files + Code Editor có số dòng/highlight + Blackout Cam tích hợp gọn hoặc truy cập 1 chạm từ Vault/Quick Action + Recordings + Audit Log)
     5. **System** (Providers, Keychain, Theme & Appearance, Custom Shortcuts, Diagnostics)
   - *(Hoặc giữ 5 tab với Blackout Cam là 1 tab riêng và đưa Packages vào trong Agent/System — chọn phương án UX gọn nhất và chứng minh lý do).*
2. **Theme Engine & Tùy chỉnh giao diện đầy đủ (lưu bền vững):**
   - Ít nhất **5 theme chất lượng cao**: *Obsidian OLED* (thuần đen tiết kiệm pin), *Tokyo Night*, *Catppuccin Mocha*, *Dracula Pro*, *Solarized Dark*.
   - Tùy chỉnh: **Font chữ monospace** (`SF Mono`, `Menlo`, `Courier`), **cỡ chữ** (11pt–18pt), **khoảng cách dòng**, **màu nhấn (Accent Color)**, mật độ giao diện (Compact / Comfortable), và bật/tắt hiệu ứng kính mờ (Material / Liquid Glass style iOS 27).
3. **Tùy chỉnh Phím tắt & Thanh Extra Keys (Custom Shortcuts):**
   - Cho phép người dùng **tự thêm / sửa / xóa / kéo sắp xếp lại** các phím trên thanh Extra Keys của Terminal (ví dụ thêm macro `codex `, `agy `, `python3 `, `git status`, `CTRL+C`, `TAB`, `ESC`, `|`, `>`).
   - Hỗ trợ đầy đủ **phím tắt bàn phím cứng / iPadOS / Bluetooth** (`.keyboardShortcut`): `Cmd+K` (Clear), `Cmd+N` (New Session), `Cmd+1..5` (Chuyển tab), `Cmd+V` (Paste văn bản hoặc ảnh), `Cmd+.` / `Ctrl+C` (Ngắt lệnh/Agent đang chạy), `Cmd+Shift+C` (Copy output mới nhất).
4. **Hiển thị Markdown, Code Block & Diff đẹp chuẩn ứng dụng cao cấp:**
   - Trong `AgentConsoleView`: parse Markdown (tiêu đề, in đậm, danh sách, bảng, inline code, fenced code blocks với tô màu cú pháp theo ngôn ngữ Python/Swift/JS/JSON/Bash + nút **Copy** 1 chạm ở góc mỗi code block + nút **Run in Python/Shell** ngay trên code block!).
   - Thẻ Tool Call gọn đẹp: icon trạng thái, thời gian chạy, xem nhanh diff xanh/đỏ cho `edit_file`, copy output 1 chạm.
   - Trong `WorkspaceVaultView`: trình soạn thảo code có **đánh số dòng**, **tìm kiếm trong file**, nút **Run** trực tiếp (chạy `.py` bằng CPython, `.js` bằng JavaScriptCore), và **Copy toàn file / Paste / Share**.

#### Nhóm 5 — Kiểm Chứng Toàn Diện & CI Build Sạch
1. Kiểm tra lại toàn bộ `project.yml`, `Info.plist`, `fetch_python_ios.sh`, `.github/workflows/build-ipa.yml` đảm bảo **không cần entitlement trả phí**, chạy sạch từ đầu tới cuối trên `macos-latest` và xuất `AgentDeck-iOS-unsigned.ipa` + `.sha256`.
2. Viết script kiểm tra tự động (Python/Swift static checks + kiểm tra mọi JSON/plist/YAML/bash/embedded Python AST) và chạy kiểm chứng trước khi báo hoàn thành.

---

### 2. ĐỊNH DẠNG ĐẦU RA YÊU CẦU
Thực hiện theo 2 pha rõ ràng:
- **Pha 1 (Báo cáo phản biện ngắn gọn):** Đưa bảng **Self-Critique Matrix** cho 5 nhóm trên (lỗi tìm thấy ở file/dòng nào → phương án sửa dứt điểm → rủi ro còn lại trên iOS 27).
- **Pha 2 (Triển khai đầy đủ mã nguồn):** Viết và cập nhật hoàn chỉnh toàn bộ file cần thiết trong `AgentDeck-iOS/`, chạy bộ kiểm chứng tĩnh, và báo cáo chính xác danh sách file đã sửa/thêm, những gì đã xác minh được, và những gì cần test trên Xcode/iPhone iOS 27 thật.

## KẾT THÚC PROMPT
