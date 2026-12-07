# DESIGN SYSTEM CHUẨN iOS 27 & BẢN ĐỒ CÔNG CỤ CHUYÊN SÂU (`AgentDeck Studio`)

Tài liệu thiết kế giao diện đạt chuẩn app thương mại cao cấp (phong cách **Linear / Warp / Raycast / Blink / Runestone** trên **iOS 27 Liquid Glass**) cùng danh mục đầy đủ các nhóm công cụ power-user mở rộng cho tương lai.

---

## PHẦN 1 — DESIGN SYSTEM CHUẨN ĐẸP CHO iOS 27 (KHÔNG LÀM GIAO DIỆN "PROTOTYPE RẺ TIỀN")

### 1. Quy tắc vàng tách lớp iOS 27 (`Liquid Glass` vs `OLED Content`)
- **Lớp nội dung đọc / Terminal / Code Editor (tuyệt đối KHÔNG dùng kính mờ đè chữ):**
  - 4 tầng độ sâu OLED dịu mắt (không dùng xanh lá neon `#00FF00` gắt mắt kiểu hacker cũ):
    - `bgCanvas`: `#06080D` (hoặc `#000000` ở chế độ *Obsidian OLED*)
    - `bgSurface`: `#0D1118` (khung chat, sidebar, file list)
    - `bgElevated`: `#151B26` (thẻ Tool Call, Code Block, Modal card)
    - `hairlineBorder`: `rgba(255, 255, 255, 0.08)` (`0.5pt` sắc nét, kèm viền sáng đỉnh card `rgba(255,255,255,0.12)` tạo chiều sâu thật)
- **Lớp điều khiển nổi (dùng chuẩn iOS 26/27 Liquid Glass):**
  - Thanh công cụ nổi, nút Stop/Run, thanh chọn Model (`codex` / `agy`), Command Palette `Cmd+K`, HUD Camera dùng **`.glassEffect(.regular.interactive(), in: .capsule)`** gom trong **`GlassEffectContainer`** (fallback tự động về `.ultraThinMaterial` trên iOS 18–25 và tự tắt kính khi bật *Reduce Transparency*).
- **Bảng màu ngữ nghĩa tinh tế (Semantic Accents — hỗ trợ đổi theo 5 Theme):**
  - *Primary Action / Codex:* Emerald dịu `#34D399` (không chói)
  - *Gemini / AGY:* Sky-Cyan `#38BDF8`
  - *Python / Warning:* Amber `#FBBF24`
  - *Destructive / Error / Recording:* Coral Red `#FB7185`
  - *Text Primary / Secondary / Muted:* `#F3F6FC` / `#94A3B8` / `#64748B`

### 2. Kiểu chữ, lưới khoảng cách & công thái học 1 tay trên iPhone
- **Typography:**
  - Giao diện UI: `SF Pro` (`17pt` semibold title, `15pt` body, `13pt` subhead, `11pt` uppercase tracking `+0.6` section label).
  - Terminal / Code / Diff / Số liệu: **`SF Mono`** với `.monospacedDigit()` (tránh nhảy số khi đếm giây/ms/dung lượng), `lineSpacing: 3–4pt` dễ đọc trên màn hình nhỏ.
- **Lưới 8pt & Vùng chạm 44pt:**
  - Lề màn hình cố định `16pt`, khoảng cách giữa card `12pt`, bo góc thống nhất **concentric radius** (`Card 16pt` → `Inner block 10pt` → `Pill/Badge 999pt`).
  - Mọi nút bấm chính đều đạt tối thiểu `44x44pt`; mọi khu vực tương tác chính (ô nhập lệnh, thanh Extra Keys, nút chuyển agent, nút dán ảnh/chữ) nằm ở **1/3 dưới màn hình** để bấm bằng ngón cái không phải với tay.

### 3. Bố cục 5 Tab + Command Palette (`Cmd+K`) + Dynamic Island
- **5 Tab cố định (KHÔNG BAO GIỜ có tab `"More ..."`):**
  1. `Terminal` — `SwiftTerm` VT100/Xterm thật + thanh phím tắt tùy chỉnh gắn sát bàn phím (`inputAccessory` / `.keyboard` toolbar), giữ nguyên focus khi Enter.
  2. `Agent` — Chat đa phương thức (Text + Ảnh + Voice), Streaming mượt 60fps, thẻ Tool Call thu gọn được, Diff xanh/đỏ rõ ràng, Code Block có tô màu + 2 nút `[▶ Run]` và `[📋 Copy]`.
  3. `Workbench` — Lưới **Bento Grid** đẹp mắt hiển thị các Mini-Apps có thể bật/tắt & ghim: *Web Studio*, *API/Network Lab*, *Git Client*, *Camera & Audio Lab*, *IPA Signer (ESign)*, *CyberChef/Crypto*, *Packages & OTA*.
  4. `Files` — Kiểu **Filza + VS Code**: đường dẫn Breadcrumb bấm nhảy nhanh, tìm kiếm tức thì, xem trước đa định dạng (`Runestone` Code Editor, Hex, Plist, SQLite, `QuickLook`).
  5. `System` — Giao diện dạng thẻ cấu hình gọn đẹp (không dùng `Form` xám thô): Providers & Keychain, Theme Studio (xem trước màu trực tiếp), Custom Extra Keys, Shortcuts, Face ID Vault, Diagnostics.
- **Universal Command Palette (kiểu Raycast / Spotlight):** Kéo nhẹ từ trên xuống hoặc bấm nút Search/Kính lúp nổi → gõ 2–3 chữ để nhảy ngay vào bất kỳ file, lệnh, tool, host SSH hay module nào.
- **Dynamic Island & Lock Screen Live Activities (`ActivityKit`):**
  - Khi `codex`/`agy` đang chạy bước `4/14`, khi `pip` đang tải gói, khi đang **ghi âm nền**, hoặc khi **Web Dev Server / Wi-Fi File Server** đang mở → hiện trạng thái trực tiếp trên Dynamic Island & màn hình khóa!

### 4. Danh sách 8 điều CẤM tuyệt đối (Anti-Ugly Checklist)
1. **Cấm** nhồi >5 tab gây tràn `"More (...)"` trên iPhone.
2. **Cấm** hiển thị câu trả lời AI bằng `Text()` thô không parse Markdown / không tô màu code / không có nút Copy 1 chạm.
3. **Cấm** dùng nền kính mờ phía sau chữ code/terminal nhiều dòng.
4. **Cấm** đóng bàn phím sau khi nhấn Enter trong Terminal hoặc để nút Extra Keys làm giật bàn phím.
5. **Cấm** dùng xanh lá neon `#00FF00` trên đen làm màu chủ đạo (nhìn cũ và mỏi mắt).
6. **Cấm** để tác vụ chạy nền không có phản hồi thị giác (mọi bước tool/tải/compile đều phải có thanh trạng thái + nút **Stop** thật sự + rung haptic tinh tế).
7. **Cấm** đọc file/video đồng bộ trên `MainActor` làm giật khung hình khi cuộn.
8. **Cấm** chồng gesture xung đột ở màn hình Blackout (tránh bẫy người dùng kẹt ở độ sáng 0).

---

## PHẦN 2 — CÁC NHÓM CÔNG CỤ CHUYÊN SÂU BỔ SUNG (NGOÀI PYTHON / CLANG / WEB / FILZA / ESIGN)

| # | Nhóm công cụ | Tính năng cụ thể chạy được trên iOS 27 (0 entitlement đặc quyền) | Công nghệ / Framework chuẩn |
|---|---|---|---|
| **1** | **Network & API Lab** *(Postman + LAN Scanner)* | Gửi REST/GraphQL/WebSocket, lưu Collection, tự sinh/import `cURL`, xem JSON dạng cây, kiểm tra chứng chỉ TLS, DNS over HTTPS (`dig`), **mDNS/Bonjour LAN Scanner** (tự tìm PC/Ollama/SSH trong mạng Wi-Fi). *(Lưu ý: bắt gói toàn hệ thống kiểu Wireshark/MITM cần `NEPacketTunnelProvider` trả phí, không dùng được trên Apple ID miễn phí).* | `URLSessionWebSocketTask`, `Network.framework` (`NWBrowser`, `NWConnection`) |
| **2** | **Git Client chuyên nghiệp** *(kiểu Working Copy)* | Clone/Fetch/Pull/Push HTTPS & SSH, tạo khóa `Ed25519` lưu **Keychain/Secure Enclave**, xem nhánh/lịch sử commit, Diff từng hunk, Stage từng file, tích hợp thẳng cho `codex`/`agy`. | `libgit2` (`lg2` / `ios_system`) + `CryptoKit` |
| **3** | **CyberChef Offline & RE Bench** | Encode/Decode Base64, Hex, URL, JWT Inspector, AES-GCM/ChaCha20/HMAC/SHA-256/CRC32, **Regex Tester trực quan tô màu từng capture group**, Cron Evaluator, trích chuỗi & parse header Mach-O / `.ipa` / `.mobileprovision`. | `CryptoKit`, `NSRegularExpression`, Python 3.13 |
| **4** | **Media & Document Studio** | Cắt/ghép/nén video, tách âm thanh MP3/M4A/WAV, đổi định dạng ảnh (`HEIC↔PNG↔JPG↔WebP`), xóa EXIF metadata, gộp/tách/nén PDF, chuyển Markdown/HTML sang PDF. | `AVFoundation`, `CoreImage`, `PDFKit`, `WebKit` |
| **5** | **Offline Knowledge Base & Local RAG** | Đánh chỉ mục toàn bộ ghi chú, mã nguồn, tài liệu trong Workspace để `codex`/`agy` tìm ngữ nghĩa offline cực nhanh không tốn token đọc cả thư mục. | SQLite **FTS5** + `NaturalLanguage.framework` (`NLEmbedding`, 0 MB) |
| **6** | **Automation & Share Extension** | Tạo chuỗi workflow nhiều bước (Trigger: Shortcuts / Action Button / Share Sheet từ Safari, Telegram, Photos → OCR ảnh / chạy Python / gọi `agy` hoặc `codex` / gửi Telegram/Discord webhook / lưu Vault). | `AppIntents`, Share Extension, `URLSession` |
| **7** | **Face ID Encrypted Vault** | Khóa riêng thư mục ghi âm, video Blackout Cam, chứng chỉ `.p12`, khóa SSH, và API keys bằng Face ID / Touch ID + mã hóa File Protection của iOS. | `LocalAuthentication`, `Security.framework`, `FileProtectionType` |
| **8** | **Live Activities & Widgets** | Hiển thị tiến độ AI Agent (`Step 4/12`), ghi âm nền, Web Server / Wi-Fi Server ngay trên **Dynamic Island** và **Lock Screen** + Widget khởi chạy nhanh. | `ActivityKit`, `WidgetKit` |
