# PROMPT GIAO VIỆC PHA 2 — KIỂM TOÁN TOÀN BỘ v3.0, CHUẨN HÓA HỆ THỐNG SUY LUẬN AI & NGHIÊN CỨU TÍCH HỢP CHUYÊN SÂU (`AgentDeck-iOS`)

> Sao chép toàn bộ nội dung từ mục **BẮT ĐẦU PROMPT** trở xuống để giao cho AI kiểm toán (đặc biệt hiệu quả với AI có sẵn `swiftc` / `clang` / `shellcheck` để kiểm cú pháp & typecheck thật).

---

## BẮT ĐẦU PROMPT

Bạn là **Principal iOS Systems Architect, AI Agent Runtime Engineer & Security Reviewer**. Dự án `AgentDeck-iOS` tại thư mục `AgentDeck-iOS/` vừa được nâng cấp lên **v3.0** (43 file Swift, bổ sung Workbench Bento 5 tab, Web Studio + `NWListener` HTTP Server, Audio Studio ghi âm nền + `Speech.framework`, Filza Universal File Lab `Hex/Mach-O/Plist/SQLite3/QuickLook`, Vision OCR offline, Net & Crypto Lab, Face ID Lock, Command Palette `Cmd+P`, và các lệnh CLI `web`, `web-pkg`, `rec`, `inspect`).

Nhiệm vụ của bạn gồm **3 phần bắt buộc** — phải đọc toàn bộ mã nguồn thật trước khi kết luận, suy nghĩ kỹ từng đoạn, **không sửa ẩu gây bug mới**, và **kiểm chứng bằng công cụ thật (`swiftc`, `clang`, `verify_static.sh`, `verify_static.py`, `verify_bundle.py`, `shellcheck`)**:

---

### PHẦN 1 — KIỂM TOÁN & VÁ TRIỆT ĐỂ TOÀN BỘ CODE v3.0 VỪA THÊM
Hãy kiểm tra toàn diện bằng `swiftc` / phân tích tĩnh + mô phỏng runtime trên iOS 27 thật, đặc biệt soi kỹ các điểm rủi ro sau:
1. **Biên dịch & SDK Apple (Xcode 26 / Xcode 27, deployment target iOS 18.0):**
   - Kiểm tra tất cả import mới (`WebKit`, `Network`, `Darwin`, `Speech`, `Vision`, `QuickLook`, `SQLite3`, `LocalAuthentication`, `AVFoundation`, `AVKit`, `PhotosUI`, `UniformTypeIdentifiers`) xem có thiếu framework linkage, sai signature API iOS 18–27, sai `@MainActor` / `nonisolated`, hoặc xung đột `Sendable` không.
   - Kiểm tra `WebDevServerService.swift`: xử lý partial TCP reads (request lớn hơn 1 packet), HTTP header parsing, đóng `NWConnection` sạch không rò rỉ socket, binding `127.0.0.1` vs `0.0.0.0` (an toàn khi bật LAN server — cân nhắc cảnh báo/chỉ bind `127.0.0.1` mặc định trừ khi user bật tùy chọn "Expose on LAN"!).
   - Kiểm tra `AudioRecorderService.swift`: quyền `AVAudioApplication.requestRecordPermission`, xung đột `AVAudioSession` khi chuyển qua lại giữa **Audio Studio** và **Blackout Cam** (đảm bảo không bị lỗi category `.playback` vs `.playAndRecord`), hủy `SFSpeechRecognitionTask` nếu người dùng thoát màn hình giữa chừng, và xác minh rủi ro `UIBackgroundModes: [audio]` khi ký bằng Free Personal Team (nếu cần, tách tùy chọn trong workflow/docs).
   - Kiểm tra `FileInspectorService.swift` & `FileInspectorViews.swift`: kiểm tra giới hạn an toàn Mach-O parser (tránh integer overflow/out-of-bounds trên binary hỏng/malformed!), `SQLite3` read-only + chặn đường dẫn thoát sandbox, `PlistEditorView` tránh crash khi mở file không phải plist, `QuickLookPreview` xử lý vòng đời file URL sạch.
   - Kiểm tra `NetCryptoLabView.swift`: vòng đời `URLSessionWebSocketTask` (tránh memory leak / retain cycle khi đóng view), giới hạn kích thước response HTTP, timeout rõ ràng, và `LANServiceScanner` dừng sạch khi rời view.
   - Kiểm tra `BlackoutCameraView.swift`, `TerminalView.swift`, `AgentConsoleView.swift`, `WorkspaceVaultView.swift`, `WorkbenchView.swift`, `CommandPaletteView.swift`, `RootTabView.swift`: kiểm tra bố cục màn nhỏ iPhone SE / iPhone thường / iPad, Dynamic Type, bàn phím ảo, focus, không có `NavigationStack` lồng nhau, và đồng bộ toàn bộ 5 theme.
   - Kiểm tra lại `scripts/embed_python_ios.sh` (đoạn sinh `CFBundleIdentifier = py-$safe_module`), `scripts/verify_bundle.py`, `scripts/verify_static.sh`, `scripts/verify_static.py`, và `.github/workflows/build-ipa.yml`.

---

### PHẦN 2 — PHÂN TÍCH & CHUẨN HÓA HỆ THỐNG SUY LUẬN AI AGENT (`AgentRuntime`, `AgentStreaming`, `ToolRegistry`, `AgentApproval`, `AgentModels`)
Đây là trọng tâm cốt lõi — hãy phân tích sâu và nâng cấp bộ máy suy luận của **`codex` (ChatGPT/OpenAI)**, **`agy`/`gemini` (Google Gemini Native REST)** và **Apple On-Device FoundationModels** lên chuẩn production:
1. **Kiến trúc vòng lặp suy luận (Reasoning & Execution Control):**
   - **Phát hiện vòng lặp kẹt (Stuck / Repeated-Failure Detector):** Nếu AI gọi lặp lại cùng 1 tool với cùng tham số thất bại >=2 lần, tự động bơm tín hiệu phản hồi hệ thống buộc model đổi chiến lược hoặc hỏi người dùng thay vì đốt hết 14 bước.
   - **Quản lý ngữ cảnh & nén hội thoại (Context Budgeting & Compaction):** Hiện lịch sử chỉ cắt `.suffix(24)` thô (có thể cắt đứt cặp `tool_calls`/`tool` hoặc vượt context limit khi output tool dài). Thiết kế bộ cắt/nén an toàn theo biên turn hoàn chỉnh + ước lượng kích thước ký tự/token và tóm tắt output tool cũ quá dài.
   - **Phân tách rõ Tool Output & Diagnostics:** Chuẩn hóa kết quả trả về từ `ToolRegistry` (trạng thái `ok/error`, `exit_code`, `elapsed_ms`, gợi ý sửa lỗi ngắn khi tool fail, giới hạn byte thông minh giữ cả đầu + cuối log thay vì chỉ cắt đuôi mất traceback Python!).
   - **Tích hợp đầy đủ tool mới của v3 vào `ToolRegistry` + `AgentApproval`:** Xem xét cấp quyền trực tiếp và có kiểm duyệt cho các tác vụ v3 (`web_server`, `inspect_file`, `audio_transcribe`, `ocr_image`, `web_pkg_install`) với chính sách duyệt rõ ràng (ví dụ: không cho AI tự ý bật LAN server công khai hay tải URL ngoài allowlist nếu chưa duyệt!).
2. **Độ bền khi chạy dài & đa phương thức:**
   - Kiểm tra lại `AgentStreaming.swift` cho mọi biến thể SSE thực tế của OpenAI (`choices[].delta`, `tool_calls` có `null`, `usage`, `[DONE]`) và Gemini (`candidates[].content.parts[]`, `thought: true`, `thoughtSignature`, nhiều `functionCall` trong 1 lượt, `finishReason` như `STOP`, `MAX_TOKENS`, `SAFETY`, `RECITATION`, `MALFORMED_FUNCTION_CALL`).
   - Kiểm tra `AgentCheckpoint` khi khôi phục sau force-quit/rớt mạng: đảm bảo không bao giờ gửi thiếu `tool_call_id` (OpenAI) hoặc `functionResponse` lệch thứ tự (Gemini), không bị nhân đôi tin nhắn user/assistant trong `sessions.json`.
   - Nâng cấp luồng gửi ảnh/transcript từ **Vision OCR** & **Audio Studio** sang `AgentConsoleView` (truyền trực tiếp vào draft prompt/attachment của phiên Agent thay vì chỉ copy vào clipboard!).

---

### PHẦN 3 — NGHIÊN CỨU PHƯƠNG ÁN TÍCH HỢP KỸ THUẬT CHO GIAI ĐOẠN TIẾP THEO (CHƯA NHỒI BỪA VÀO BUILD NẾU CHƯA XÁC MINH ĐƯỢC)
Đọc thêm 3 tài liệu thiết kế trong repo (`NGHIEN-CUU-KIEN-TRUC-CHUAN.md`, `LO-TRINH-SUPER-APP-IOS27.md`, `HE-SINH-THAI-CONG-CU-TOAN-DIEN.md`, `DESIGN-SYSTEM-IOS27.md`) rồi nghiên cứu và xuất bản một kế hoạch tích hợp kỹ thuật có chứng cứ (kèm rõ điều kiện tương thích Xcode 26/27 + Free Apple ID + dung lượng `.ipa`) cho 5 khối nâng cao sau:
1. **`SwiftTerm` (`migueldeicaza/SwiftTerm`)**: Cách bọc `UIViewRepresentable` giữ nguyên thanh Extra Keys, Copy/Paste, ANSI TrueColor, và không xung đột với `TermuxShellEngine` hiện tại.
2. **`Citadel` (`orlandos-nl/Citadel`)**: Cách tích hợp SSH + PTY + SFTP (khóa Ed25519 lưu Keychain) và cấp tool `ssh_exec` có Approval Gate cho `codex`/`agy`.
3. **`WasmKit` (`swiftwasm/WasmKit`, pure Swift, 0 JIT)**: Cách chạy các công cụ `.wasm` WASI tải OTA (`jq.wasm`, `rg.wasm`, và biên dịch C/C++ `clang.wasm` + `wasi-libc`) kèm giới hạn RAM/thời gian chạy và cơ chế ngắt `CTRL+C` an toàn.
4. **Offline Local RAG cho AI Agent**: Thiết kế chỉ mục tìm kiếm mã nguồn & ghi chú bằng **SQLite FTS5** (đã có sẵn `SQLite3` trong iOS, 0 MB!) + `NaturalLanguage.framework` (`NLEmbedding`) để `codex`/`agy` truy vấn codebase lớn chính xác, ít tốn token.
5. **Module ký IPA kiểu ESign/Feather (`khcrysalis/Zsign-Package`)**: Đánh giá chính xác ràng buộc ký `.p12`/`.mobileprovision`, tiêm `.dylib` (`LC_LOAD_DYLIB`), và cơ chế loopback HTTPS `itms-services://` trên iOS 26/27 (những điểm nào hoạt động offline vs điểm nào cần TLS domain/server trung gian).

---

### ĐẦU RA BẮT BUỘC
1. **Báo cáo kiểm toán & tự phản biện ngắn gọn** (cập nhật vào `AUDIT.md` hoặc báo cáo riêng): liệt kê chính xác từng lỗi tìm thấy ở file/dòng nào trong v3.0, lỗi trong hệ thống suy luận AI, và cách đã sửa.
2. **Triển khai sạch toàn bộ bản vá Phần 1 & Phần 2** vào `AgentDeck-iOS/` (giữ code gọn, sạch, dễ bảo trì, không phá UI 5 tab).
3. **Chạy toàn bộ kiểm chứng thật** (`swiftc`, `clang`, `scripts/verify_static.sh`, `scripts/verify_static.py`, unit/protocol tests trong `scripts/verify_protocols.swift` — bổ sung test cho các logic mới vừa sửa!).
4. **Bản thiết kế tích hợp chi tiết cho Phần 3** (ghi rõ phiên bản SPM đã xác minh, ước tính dung lượng `.ipa`, rủi ro build/signing trên iOS 27, và đề xuất thứ tự ghép từng module để mỗi PR đều build xanh 100%).

## KẾT THÚC PROMPT
