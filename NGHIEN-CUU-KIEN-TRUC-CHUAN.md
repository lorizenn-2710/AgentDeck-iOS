# NGHIÊN CỨU KIẾN TRÚC CHUẨN — TẠI SAO APP TERMUX TRÊN iOS NẶNG 200 MB – 1,8 GB & STACK CHUẨN CHO iOS 27

## 1. Giải mã dung lượng: Vì sao `a-Shell` / Termux nặng hàng trăm MB đến vài GB?

| Ứng dụng / Thành phần | Dung lượng thực tế | Chiếm chỗ bởi cái gì? |
|---|---|---|
| **`a-Shell` (bản full trên iOS)** | **~1,6 – 1,8 GB** sau khi cài | **TeXLive / LaTeX** (~600–800 MB) + **Clang/LLVM + `wasi-libc`** (~250–350 MB) + **Python + `numpy`/`scipy`/`pandas`/`matplotlib`** biên dịch sẵn (~250–400 MB) + **FFmpeg** (~80 MB) + **`ios_system` (100+ lệnh Unix C)** (~60 MB). |
| **`a-Shell mini` (iOS)** | **<200 MB tải (~350 MB cài)** | Bỏ TeXLive, bỏ Clang/LLVM, bỏ các gói data-science nặng; giữ lại `ios_system` + Python core + `vim` + `lg2` (libgit2) + `ssh` + `curl`. |
| **`iSH` (Alpine Linux x86 trên iOS)** | **~30 MB ban đầu → 0,5–2 GB** sau `apk add` | Giả lập CPU x86 user-mode (không JIT → chậm 10–30x); cài Node.js 20+ cho `codex`/`gemini-cli` thường văng **`Illegal instruction`**. |
| **Termux (Android) cài Python + Codex + Gemini CLI** | **~500 MB – 1,5 GB** | Android phải cài cả `nodejs` (~80 MB) + `npm` + `node_modules` của `codex-cli`/`gemini-cli` (~200–350 MB) + `python` + `git` + `openssl` + `openssh`. |
| **Local LLM offline (`llama.cpp` / MLX GGUF)** | **1,5 GB – 5 GB / model** | Trọng số mô hình AI chạy offline (nên tải **trong app sau khi cài**, không nhét vào `.ipa` để tránh Sideloadly/SideStore lỗi khi ký). |
| **`AgentDeck-iOS` v2 hiện tại** | **Mã nguồn Swift ~250 KB → `.ipa` thực tế ~60–90 MB (~150–220 MB cài)** | Phần mã nguồn nhẹ vì **chưa tải `Python.xcframework` tại máy Linux** (CI GitHub Actions tải BeeWare CPython 3.13 + stdlib thêm ~45–70 MB vào `.ipa`), và `codex`/`agy` viết bằng **Swift native gọi thẳng REST API (~1–2 MB)** thay vì kéo 300 MB Node.js! |

---

## 2. Đánh giá trung thực: Bản `AgentDeck-iOS` v2 hiện tại dùng được đến đâu?

### Đã dùng được thật (sau khi CI build ra `.ipa` kèm CPython 3.13)
- Chạy **CPython 3.13 ARM64 native** (tốc độ thật, không giả lập x86) + toàn bộ stdlib (`json`, `sqlite3`, `urllib`, `asyncio`, `zipfile`, `re`, `hashlib`...).
- Cài mọi gói **pure-Python** từ PyPI qua `pip` (`requests`, `beautifulsoup4`, `pyyaml`, `rich`, `httpx`, `click`, `pydantic`-pure...).
- Chạy **`codex` (ChatGPT/OpenAI)** và **`agy` / `gemini` (Google Gemini Native REST)** trực tiếp trong Terminal với vòng lặp gọi 19 công cụ lập trình mà **không bị crash Node.js** như iSH.
- Quay tắt màn hình **Blackout Cam** (OLED `#000000` + cảm biến tiệm cận + phím âm lượng).

### Còn thiếu gì so với đẳng cấp `a-Shell mini` / `Blink Shell` (~150–350 MB chuẩn production)?
1. **Chưa có bộ lệnh C/BSD biên dịch thật (`holzschu/ios_system`):** Hiện các lệnh `awk`, `sed`, `grep`, `tar`, `git` trong `TermuxShellEngine.swift` là bản rút gọn viết bằng Swift — chưa có `git clone`/`push`/`pull` (libgit2 thật), chưa có `vim`, `jq`, `openssl`, `dig`/`ping`.
2. **Chưa có giả lập VT100/Xterm thật (`migueldeicaza/SwiftTerm`):** Đang render bằng `LazyVStack` SwiftUI nên chưa chạy được ứng dụng TUI tương tác (như `vim`, `htop`, `tmux`, interactive SSH).
3. **Chưa có SSH + SFTP client thật (`orlandos-nl/Citadel` trên `swift-nio-ssh`):** Trên iOS chưa jailbreak, SSH tới VPS/PC Linux là "cánh tay nối dài" bắt buộc khi bạn cần chạy `docker`, `gcc`, `apt`, hoặc Node.js 22.
4. **Chưa có CA bundle `cacert.pem` + ngắt `Ctrl+C` (`PyErr_SetInterrupt`) cho CPython**, và **chưa có SSE streaming + dán/gửi ảnh (Multimodal Vision) + UI đẹp chuẩn iOS 27**.

---

## 3. "Gold Standard" Stack đề xuất cho `AgentDeck-iOS` v3 (~120–220 MB `.ipa`, ký được Apple ID miễn phí)

Nếu muốn một ứng dụng iOS 27 **vừa nhẹ gọn để ký nhanh bằng Sideloadly/SideStore, vừa đủ mạnh như Termux + Blink + a-Shell mini + Codex + AGY**, kiến trúc chuẩn công nghiệp gồm đúng 6 khối nguồn mở đã xác minh:

| Lớp | Thư viện / Nguồn chuẩn (iOS ARM64, 0 entitlement đặc quyền) | Dung lượng ước tính trong `.ipa` | Vai trò |
|---|---|---|---|
| **1. Terminal Emulator** | `migueldeicaza/SwiftTerm` (SPM) | ~2 MB | Giả lập VT100/Xterm thật (256/TrueColor, cursor, TUI, `vim`, SSH) |
| **2. Embedded Python** | `beeware/Python-Apple-support` (CPython 3.13 `Python.xcframework` + `python-stdlib` + `cacert.pem`) | ~50–70 MB | CPython 3.13 ARM64 native + `pip` PyPI pure-Python (+ tùy chọn wheel C-ext `ios_arm64` đóng gói lúc build) |
| **3. Native Unix Tools** | `holzschu/ios_system` (SPM binary XCFrameworks: `ios_system`, `files`, `text`, `tar`, `curl_ios`, `awk`, `network_ios`, `lg2`/libgit2) | ~40–70 MB | 100+ lệnh Unix C thật + `git clone/push/pull` qua `libgit2` |
| **4. Real SSH / SFTP** | `orlandos-nl/Citadel` (`swift-nio-ssh`, SPM) | ~4 MB | SSH + PTY tương tác + SFTP nối vào VPS/PC Linux & cấp tool `ssh_exec` cho `codex`/`agy` |
| **5. AI Coding Agents** | Native Swift `AgentRuntime` (OpenAI SSE + Google Gemini Native SSE + Apple FoundationModels + Vision ảnh) | ~2 MB | Chạy `codex` (ChatGPT) và `agy`/`gemini` mượt, streaming, có gửi ảnh, không tốn 300 MB Node.js |
| **6. Hardware & UI** | `AVFoundation` Blackout Cam + SwiftUI iOS 27 Theme Engine + Markdown/Code/Diff Viewer + Custom Extra Keys | ~3 MB | Giao diện đẹp, dán ảnh/chữ, copy 1 chạm, quay tắt màn hình |

**Tổng dung lượng `.ipa` sau khi build:** **~100–160 MB** (~250–380 MB khi cài lên iPhone) — tương đương `a-Shell mini` + `Blink Shell`, ký bằng Apple ID miễn phí chỉ mất ~20–40 giây, không phình 1,8 GB vì TeXLive/Clang thừa thãi, nhưng **đầy đủ công cụ thực chiến nhất trên iOS 27**.
