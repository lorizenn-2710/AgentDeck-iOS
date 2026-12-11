# Kiểm toán v0.4.0 — AgentDeck-iOS

Ngày: 2026-12-11. Người thực hiện: QA/iOS audit (phiên ZCode).
Phạm vi: `Sources/`, `Resources/Info.plist`, `project.yml`, `scripts/`, `.github/workflows/`, `docs/`.

## Tóm tắt điều hành

- **1 lỗi P0:** không thể tạo môi trường Linux nào (release image + manifest chưa tồn tại) → `apt`/`apk`/gcc/SSH
  trong Alpine đều không dùng được. Đây là tính năng đầu bảng của v0.3.0.
- **34 lỗi P1**, trong đó nặng nhất: ép giao diện tối ở 2 nơi; theme chỉ có palette tối; iPad không có
  sidebar/đa cửa sổ; Liquid Glass là dead code; không có `NetworkClient`, idle timeout, `NWPathMonitor`,
  map lỗi provider; OAuth refresh nuốt lỗi; không có test target/snapshot/XCUITest; không có migration,
  backup, lọc secret; 148 chuỗi UI tiếng Anh.
- **21 lỗi P2** (đánh bóng/thiếu nhãn/định dạng).
- **Điểm đã tốt:** 5 tab không lồng NavigationStack; không có nút no-op thuần; SSE xử lý đa dòng/CRLF/BOM;
  có checkpoint resume, diff trước khi ghi, Keychain không access group, tar/gzip round-trip, router test.
- **Không thể tuyên bố “đã chạy trên iOS”** cho bất kỳ mục nào: phiên này không có macOS/simulator/iPhone.


## 0. Phương pháp và giới hạn bằng chứng

- **Nền mã nguồn:** nhánh `main`, `9925061` (docs) trên `335a157` (v0.3.0 Hybrid Linux); trước đó `b3dab25`
  (v0.2.0). Working tree đã được commit trong phiên audit này; **chưa có build/CI nào cho v0.3.0**.
- **Đã chạy được trong phiên:** đọc mã, grep toàn kho, `scripts/verify_static.sh` (pass, 70 file Swift),
  `scripts/test_router.sh` (`ROUTER_TESTS_OK`), `gh release view`, `gh run list`.
- **Không chạy được trong phiên:** macOS/Xcode/simulator, iPhone thật, chụp ảnh giao diện, đo khởi động,
  kiểm tra mạng thật. Vì vậy:
  - Mọi ô trong §4 ghi **“chưa chạy”** nghĩa là *không có bằng chứng*, không phải “đạt”.
  - Không mục nào trong tài liệu này được coi là “đã hoạt động trên iOS”.
- **Bằng chứng CI gần nhất:** run `48768414853` (v0.2.0, build + release success). Không có run nào cho
  working tree v0.3.0. `gh release view linux-images-v1` → *release not found*;
  `gh run list --workflow build-linux-images.yml` → HTTP 404 (workflow chưa có trên remote).

## 1. Đối chiếu “sự thật đã xác minh” trong prompt với mã hiện tại

| # | Prompt ghi | Trạng thái thực tế | Bằng chứng |
|---|---|---|---|
| 1 | `UIUserInterfaceStyle = Dark` ép giao diện tối | **Vẫn còn, và còn ép thêm trong mã** | `Resources/Info.plist:80-81`, `Sources/App/AgentDeckApp.swift:23` |
| 2 | `NS*UsageDescription` viết tiếng Anh | **Đã sửa**: toàn bộ mô tả quyền là tiếng Việt | `Resources/Info.plist:49-55, 82-93`; `scripts/verify_static.py:53-57` chặn hồi quy |
| 3 | `UIApplicationSupportsMultipleScenes` đã có | **Sai**: đang là `false` | `Resources/Info.plist:57-58` |
| 4 | `NSAllowsLocalNetworking` | Có | `Resources/Info.plist:45-46` |
| 5 | `NSBonjourServices` (`_ssh._tcp`, `_http._tcp`, `_smb._tcp`) | Có | `Resources/Info.plist:84-89` |
| 6 | `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace` | Có | `Resources/Info.plist:42-43, 60-61` |
| 7 | `UIBackgroundModes = audio` | Có | `Resources/Info.plist:94-97` |
| 8 | `TARGETED_DEVICE_FAMILY = 1,2` | Có | `project.yml:13` |
| 9 | Deployment target 18.0 | Có | `project.yml:5,35` |
| 10 | `CFBundleDevelopmentRegion = vi` | Có | `Resources/Info.plist:7-8` |
| 11 | Có `InfoPlist.xcstrings` hoặc `vi.lproj` | **Không có file nào**; chuỗi nằm cứng trong plist | `find` không thấy `.xcstrings/.lproj/.strings` |
| 12 | Có `Localizable.xcstrings` | **Không có** | như trên |
| 13 | Có `scripts/check_strings.py` | **Không có** | `ls scripts` |
| 14 | Có snapshot/XCUITest/test target | **Không có** | `project.yml:31-90` chỉ có app target; CI chỉ `xcodebuild ... build` |

## 2. Kiểm kê tính năng

### 2.1 Năm tab gốc

| Tab | Màn hình | File | Ghi chú |
|---|---|---|---|
| 0 · Terminal | `TerminalView` | `Sources/Views/TerminalView.swift` | SwiftTerm, một phiên duy nhất |
| 1 · Trợ lý AI | `AgentConsoleView` | `Sources/Views/AgentConsoleView.swift` | Chat + tool calls + checkpoint |
| 2 · Công cụ | `WorkbenchView` | `Sources/Views/WorkbenchView.swift` | 7 mục công cụ + 2 màn phụ |
| 3 · Tệp tin | `WorkspaceVaultView` | `Sources/Views/WorkspaceVaultView.swift` | Vault + Files + camera + bản ghi |
| 4 · Hệ thống | `SystemSettingsView` | `Sources/Views/SystemSettingsView.swift` | Provider, OAuth, theme, Face ID |

Năm tab, không lồng `NavigationStack`; mỗi tab có stack riêng. Đây là điểm **đạt** so với yêu cầu §4B.

### 2.2 Chi tiết màn hình và trạng thái nút/lệnh

Ký hiệu: **✅ REAL** = chạy mã thật trên máy; **🔌 NEEDS-PC** = cần PC Bridge/máy LAN; **⛔ BROKEN** =
không dùng được trong bản này; **🎭 FAKE** = có nút nhưng không có tác dụng/không trung thực.

#### TerminalView (`Sources/Views/TerminalView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| Chạy lệnh (Return) | 200-212 | ✅ | `TermuxShellEngine.runCommandLine`, watchdog 150 s |
| Dừng tác vụ (^C) | 62-68, 162-164 | ✅ | Hủy `terminalTask` |
| Sao chép lệnh cuối / output cuối / cả màn | 71-80 | ✅ | UIPasteboard |
| Dán văn bản / ảnh đính kèm | 82, 229-239 | ✅ | Ảnh lưu vào workspace |
| Mẫu `python3 hello.py`, `help`, `sysinfo` | 90-92 | ✅ | `hello.py` được seed |
| Gợi ý hoàn thành lệnh | 138-147 | ✅ | Thay buffer |
| Phím phụ TAB, ^C, ↑, ↓, ống dẫn `\|`, >, /, -, ~ | 159-175 | ✅ | Thiếu Esc, ←, → |
| Macro tự định nghĩa | 176-180 | ✅ | Sửa ở Hệ thống → Phím tắt |
| DÁN / XÓA | 181-182 | ✅ | |
| Theme/font/cỡ chữ | 298-331 | ✅ | Lấy từ `DeckAppearance`; ANSI không remap |
| `apt ...` | engine 1011, 1530-1560 | ⛔ | Cần môi trường Linux — không tạo được (AD-D01) |
| `remote <cmd>` | engine 1002-1003 | 🔌 | HTTPS Bridge |
| Nhiều tab/phiên, chụm đổi cỡ chữ, Esc/←→ | – | **Thiếu** | AD-B04 |

#### AgentConsoleView (`Sources/Views/AgentConsoleView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| Gửi tin nhắn | 463-473, 532-597 | ✅ | Cần key/OAuth/on-device |
| Dừng (toolbar + composer) | 179-185, 452-461 | ✅ | Hủy `agentTask` |
| Phiên mới / chuyển / xóa phiên | 87-91, 123-138, 187-193 | ✅ | Lưu `sessions.json` |
| Chuyển agent | 150-156, 318-331 | ✅ | Tạo phiên nếu cần |
| Chính sách duyệt | 196-200 | ✅ | `AppStorage` |
| Auto-loop | 201, 561, 578-595 | ✅ | Tối đa 3 vòng |
| Mở Chẩn đoán | 203-210 | ✅ | Sheet |
| Cấu hình provider | 211-215, 95-105 | ✅ | Keychain |
| “Dùng Apple On-Device” | 281-285 | ✅ (iOS 26+) | iOS 18 báo không khả dụng |
| Mẫu câu hỏi | 348-365 | ✅ | |
| Resume / bỏ checkpoint | 376-385, 523-530 | ✅ | JSON trong workspace |
| Ảnh: Photos / Files / dán / xóa | 395-436 | ✅ | Tối đa 4, file ≤ 30 MB |
| Sao chép tin user / trả lời / tool | 634-666, 679-683 | ✅ | |
| Copy + Chạy khối code | `DeckMarkdown.swift:33-37` | ✅ | Gọi `runSnippet` |
| Tạo lại / Sửa / Chia sẻ tin nhắn, nút cuộn xuống, haptic | – | **Thiếu** | AD-B03 |
| Trạng thái trống/đang tải/lỗi | 250-263, 265-293, 295-370 | ✅ | Không dùng `ContentUnavailableView` |

#### WorkbenchView (`Sources/Views/WorkbenchView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| Mở Command Palette | 23-30 | ✅ | |
| 3 dòng trạng thái (pip/web/audio) | 37-51 | ✅ | `pipList()` đọc đĩa trong body (AD-E02) |
| Mở Linux / Gói / Web / Camera / Âm thanh / OCR / Mạng / Chẩn đoán | 57-179 | ✅ | Điều hướng thật |
| Nút “Tệp tin Filza” | 156-167 | ✅ | Chỉ chuyển tab; tên gây nhầm (AD-B05) |

#### WorkspaceVaultView (`Sources/Views/WorkspaceVaultView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| Nhập từ app Tệp | 60, 125-140 | ✅ | Copy vào `imports/`; không lưu bookmark (AD-D07) |
| Lưu editor / Tìm / Copy / Paste / Chia sẻ / Chạy | 152-168, 446-453 | ✅ | Có kiểm tra ghi đè |
| Tạo tệp mới | 206-215 | ✅ | |
| Bật/tắt HTTP server, sao chép URL | 96-98, 262-268 | ✅ | |
| Mở camera | 240 | ✅ | `navigationDestination` |
| Mở tệp theo loại (code/hex/plist/sqlite/QuickLook/chia sẻ) | 306-311, 404-421 | ✅ | |
| Xóa tệp (menu + swipe) | 75-79, 314-317 | ✅ | Có xác nhận |
| Bản ghi: phát / xuất Ảnh / xóa | 333-361 | ✅ | Cần quyền add-only |
| Nhật ký audit: xem / xóa | 252, 367-391 | ✅ | |

#### SystemSettingsView (`Sources/Views/SystemSettingsView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| Sửa provider | 61-68 | ✅ | Sheet |
| Ma trận tính năng / Giao diện / Phím tắt / PC Bridge / Chẩn đoán | 23-27, 121-136 | ✅ | |
| Khóa Face ID / Mật mã | 137-143 | ✅ | |
| Chính sách duyệt | 147-149 | ✅ | |
| Lưu GitHub PAT | 159-162 | ✅ | Chỉ tool agent dùng |
| Dòng “CPython đã nhúng” | 110 | 🎭 | `isCompiledIn` hard-code `true` (AD-D08) |
| Mở trang lấy API key | 241-243 | ✅ | Safari |
| Đăng nhập OAuth | 259-267 | ✅ OpenAI / ⛔ Google | Google cần `GOOGLE_OAUTH_CLIENT_SECRET` khi build |
| Đăng xuất / nhập JSON / lưu secret / kiểm tra kết nối / lưu | 274-315, 323-375 | ✅ | |
| Đổi icon | 452-479 | ✅ | Alternate icon phải có trong bundle |
| Theme / accent / font / cỡ / giãn dòng / gọn | 487-524 | ✅ | Chỉ áp cho Terminal/Editor |
| “Hiệu ứng Liquid Glass” | 525 | 🎭 | Chỉ `DeckSurface` chưa dùng (AD-A04) |
| Thêm/xóa/sắp xếp phím phụ | 588-600 | ✅ | |
| Lưu endpoint/token PC Bridge | 619-631 | ✅ (cấu hình) | 🔌 khi chạy |

#### AgentsPluginsView (`Sources/Views/AgentsPluginsView.swift`)

| Nút/lệnh | Dòng | Trạng thái | Ghi chú |
|---|---|---|---|
| 5 phân đoạn danh sách | 22-29 | ✅ | |
| Tạo SKILL.md / Agent / JS plugin / nhập JSON | 50-110, 395-413 | ✅ | |
| Cài từ catalog / PyPI / gỡ | 137-213, 377-393 | ✅ | Cần mạng |
| Kích hoạt / xóa agent | 241-262 | ✅ | Chỉ agent không built-in |
| Bật/tắt/xóa skill | 280-306 | ✅ | |
| Bật/tắt/xóa plugin | 322-340 | ✅ | JS chỉ được kiểm cú pháp khi chạy |

#### Các màn còn lại

| Màn | Nút/lệnh chính | Dòng | Trạng thái |
|---|---|---|---|
| CapabilityMatrix | Danh sách tĩnh, không nút | 124-150 | ✅ (thông tin) |
| DiagnosticsCenter | Chạy test / chép báo cáo / gửi AI / xóa log / xuất ZIP / chia sẻ / lọc | 39-51, 75-88, 127-155, 210-227 | ✅ |
| FileInspector | QuickLook / copy SHA / Hex phân trang / đọc-ghi Plist / chạy SQL | 5-55, 90, 145-172, 243-325 | ✅ |
| LinuxEnvironments | Tải lại danh mục | 36-38 | ⛔ (AD-D01) |
| LinuxEnvironments | Nhập `.tar.gz` / terminal / xuất / snapshot / khôi phục / đổi tên / xóa | 39-41, 146-204 | ✅ nếu có môi trường |
| LinuxEnvironments | Tạo từ image | 235-240 | ⛔ (AD-D01) |
| LinuxEnvironments | Route native/emu/remote, ưu tiên remote | 270-288 | ✅ (remote 🔌) |
| LinuxEnvironments | Stop/đóng PTY | 342-349 | ✅ |
| BlackoutCamera | Auto-blackout, proximity, lens, record, settings | 81-206 | ✅ |
| BlackoutCamera | “Phím âm lượng bật/tắt ghi” | 156, 170-174 | ⛔ (AD-D06) |
| BlackoutCamera | Curtain tap/long-press/Wake | 230-288 | ✅ |
| AudioStudio | Ghi/dừng, chọn ngôn ngữ, chuyển transcript, copy, phát, transcribe, chia sẻ, xóa | 33-35, 61-135 | ✅ |
| NetCryptoLab | REST / WebSocket / quét LAN / CyberChef (B64, JWT, SHA, Hex, URL, JSON, Regex) / copy | 184-593 | ✅ |
| VisionOCR | Chọn ảnh / dán / OCR / gửi text(±ảnh) / copy / lưu workspace | 19-131, 149-166 | ✅ |
| WebStudio | Duyệt web, omnibar, back/forward, reload, bookmark, gửi AI, lưu trang, mở Safari | 264-327, 523-563 | ✅ |
| WebStudio | Chọn HTML, tạo starter, preview, serve LAN, DevTools, eval JS | 347-474, 541-594 | ✅ |
| CommandPalette | 5 tab, camera, HTTP server, đổi agent, mở tệp | 23-53, 122-138 | ✅ |
| VaultCodeEditor | Sửa văn bản, tìm/thay, số dòng, theme | 16-59, 89-147 | ✅ |
| VaultCodeEditor | `language` truyền vào nhưng không dùng để tô màu | 11 | 🎭 (AD-B09) |

**Kết luận kiểm kê:** không có nút `{}`/no-op thuần; các nút “giả” đã xác định là:
Liquid Glass toggle (`SystemSettingsView.swift:525`), dòng CPython luôn “đã nhúng”
(`SystemSettingsView.swift:110`), nhãn phím âm lượng của Blackout Cam
(`BlackoutCameraView.swift:156`), và `language` của editor (`VaultCodeEditor.swift:11`).
Các màn Linux/apt bị **chặn bởi hạ tầng phát hành**, không phải do nút giả.

## 3. Đánh giá 6 màn ít giá trị

| Màn | Giá trị thật | Phụ thuộc | Khuyến nghị |
|---|---|---|---|
| `BlackoutCameraView` | Quay video nền đen/OLED, proximity, xuất Ảnh — dị biệt nhưng chạy thật | Camera/mic, phần cứng; “phím âm lượng” chưa có | **Giữ**, sửa nhãn phím âm lượng (AD-D06), đưa vào nhóm “Nâng cao” |
| `AudioStudioView` | Ghi âm nền + chép lời on-device + chuyển sang Agent | Mic + Speech on-device | **Giữ**; thêm trạng thái lỗi/retry, Việt hóa nhãn |
| `NetCryptoLabView` | REST/WS/Bonjour + bộ mã hóa offline — hữu ích cho dev | Mạng/Local Network; không cần PC | **Giữ** nhưng gom vào “Thử nghiệm”; thêm cảnh báo khi thiếu quyền LAN |
| `VisionOCRView` | OCR offline tiếng Việt/Anh, gửi ảnh cho Agent | Không | **Giữ**; là màn có trạng thái đầy đủ nhất |
| `WebStudioView` | Browser + preview + HTTP server LAN | Mạng/Wi-Fi cho LAN | **Giữ**; bổ sung nhãn VoiceOver cho 5 nút icon |
| `CommandPaletteView` | Launcher Cmd+P thật, hữu ích trên iPad | Không | **Giữ**; thêm detent hoặc tìm kiếm nổi |

Không màn nào trong 6 màn là “giả” hoàn toàn; **không đề xuất xóa**. Vấn đề là chúng đang nằm ngang hàng
với tính năng chính trong “Công cụ”, làm loãng điều hướng. Đề xuất: giữ 3 màn dùng thường xuyên
(Web, OCR, Âm thanh), gom 3 màn còn lại (Blackout, NetCrypto, Palette) vào nhóm “Nâng cao/Thử nghiệm”.

## 4. Bảng tương thích (tĩnh)

Chú giải: **R** = có rủi ro tĩnh đã thấy trong mã; **–** = chưa thấy vấn đề tĩnh; **?** = chưa chạy được.
Cột thiết bị = SE 3 375pt / 16 Pro Max / iPad Split 1/3. Cột chữ = Dynamic Type mặc định / AX3.
Cột iOS = 18.x / 26.x (cùng một mã nguồn; chỉ khác nhánh `#available`).

| Màn hình | SE3 | Pro Max | iPad 1/3 | Sáng/Tối | Chữ AX3 | iOS 18/26 | Bằng chứng rủi ro |
|---|---|---|---|---|---|---|---|
| Terminal | ? | ? | R | R | R | R | Không tab/phiên; phím phụ thiếu Esc/←→ (`TerminalView.swift:156-183`); `.frame(height: 30)` (`:195`); bàn phím ngoài chưa test |
| Trợ lý AI | ? | ? | R | R | R | R | Nền `Color(.systemBackground)` phá theme (`AgentConsoleView.swift:71`); 30pt glyph (`:299`); sheet không detent (`:95,106`) |
| Công cụ | ? | ? | R | R | R | R | Grid/List một cột; icon 30×30 (`WorkbenchView.swift:188`); `pipList()` trong body (`:38`) |
| Tệp tin | ? | ? | R | R | R | R | 8 `.sheet` trên một node (`WorkspaceVaultView.swift:61-65,81-82`); cỡ chữ mono cố định (`:295,342,372-384`) |
| Hệ thống | ? | ? | R | R | R | R | Form dài, provider sheet không detent (`SystemSettingsView.swift:39`); font 11pt (`:79`) |
| Môi trường Linux | ? | ? | R | R | R | R | Thanh tiến trình rộng cố định 220pt (`LinuxEnvironmentsView.swift:52`); terminal PTY toàn màn hình chưa test |
| Gói/Skills/AI | ? | ? | R | R | R | R | 10 chỗ font cố định 10–14pt (`AgentsPluginsView.swift:91-332`); TextEditor `Color(white:0.1)` (`:93`) |
| Chẩn đoán | ? | ? | ? | R | R | R | Không có trạng thái trống/lỗi riêng; menu icon thiếu nhãn (`DiagnosticsCenterView.swift:52-55`) |
| Web Studio | ? | ? | R | R | R | R | 5 nút icon thiếu nhãn VoiceOver (`WebStudioView.swift:290-382`); console cao cố định 120pt (`:500`) |
| Camera nền đen | ? | ? | ? | R | R | R | Nhiều cỡ cố định 8/72/76px (`BlackoutCameraView.swift:60-135`); chữ xám cứng (`:245-259`) |
| Phòng thu âm | ? | ? | ? | R | R | R | Nút ghi 44pt đạt; chữ "Microphone level"/"Transcribe audio" tiếng Anh |
| OCR | ? | ? | ? | R | R | R | Ảnh preview `maxHeight: 220` (`VisionOCRView.swift:49`); chuỗi tiếng Anh (`:58,122-127`) |
| Mạng & mã hóa | ? | ? | R | R | – | R | Chỉ màn này xử lý `dynamicTypeSize` (`NetCryptoLabView.swift:153,363`); nút icon thiếu nhãn |
| Command Palette | ? | ? | ? | R | R | R | Sheet toàn màn hình, không detent (`RootTabView.swift:68`); icon xóa thiếu nhãn (`CommandPaletteView.swift:82-86`) |

Kết luận §4: **không có ô nào được đánh “đạt”** vì không có ảnh chụp/thiết bị. Bảng này chỉ là bản đồ
rủi ro để lên kế hoạch snapshot test.

## 5. Bảng kết nối

Ký hiệu: **Có** = có code; **Không** = không có code; **?** = có code nhưng chưa kiểm chứng.

| Kênh | API key | OAuth | Refresh | 401 | 429 | 5xx | Mất mạng giữa stream | Wi-Fi↔4G | VPN | IPv6-only | Nền/quay lại |
|---|---|---|---|---|---|---|---|---|---|---|---|
| OpenAI | ? | Có (Codex PKCE) | Có (trước hạn 120 s) | Có, thử lại 1 lần | Có backoff | Chỉ 502/503 | **Không** (tự retry) | Không | Không | Không | Không thông báo |
| Gemini | ? | Có (Google, cần secret) | Có | Có, thử lại 1 lần | Có | Chỉ 502/503 | **Không** (tự retry) | Không | Không | Không | Không thông báo |
| OpenRouter/DeepSeek/Groq/xAI/Mistral | ? | Không preset | Không | Có | Có | 502/503 | Không | Không | Không | Không | Không |
| Ollama LAN | ? | – | – | Có | Có | 502/503 | Không | Không | Không | **IPv4 literal mặc định** | Không |
| Apple on-device | – | – | – | – | – | – | – | – | – | – | Chỉ iOS 26 |
| PC Bridge HTTPS | Token | – | – | Trả lỗi | Không | Không | Không | Không | ? | Phụ thuộc URL | Không |

Chi tiết code:
- Không có `NetworkClient` chung; 15+ chỗ tự tạo `URLSession`/`URLRequest` với timeout 10–120 s
  (`AgentRuntime.swift:38-40`, `BoundedHTTP.swift:25-31`, `RemoteHostBridge.swift:22`,
  `AuthKit.swift:353,413`, `LinuxEnvironmentManager.swift:114-116,224-225`…).
- Không có timeout “stream idle 60 s”; `AgentRuntime` chỉ có resource 300 s + request 65 s
  (`AgentRuntime.swift:38-39,294`).
- Retry: vòng `0...3`; chỉ 429/502/503 và `URLError` chọn lọc; **retry cả `.interruptedStream`** sau khi đã
  phát một phần text (`AgentRuntime.swift:368-380`).
- `Retry-After` chỉ đọc số giây, không đọc HTTP-date (`AgentRuntime.swift:391`).
- Lỗi provider dạng object bị ném thành `providerStopped("stream error")`, mất `error.code/type/status`
  (`AgentStreaming.swift:90`); không có Anthropic.
- OAuth refresh lỗi bị `try?` nuốt và trả token cũ (`AuthKit.swift:72-81`).
- Không có `NWPathMonitor`/banner mất mạng (grep 0 kết quả). Không phát hiện Local Network bị từ chối.
- SSH native không có (`CapabilityMatrixView.swift:64-68`); chỉ HTTPS Bridge, không keepalive/reconnect.
- Không có thông báo cục bộ khi Agent xong; background URLSession của image dùng identifier ngẫu nhiên và
  không có `handleEventsForBackgroundURLSession` (`LinuxEnvironmentManager.swift:455-458`).

## 6. Tám hành trình người dùng

| # | Hành trình | Trạng thái tĩnh | Chặn / ghi chú | Test hiện có |
|---|---|---|---|---|
| 1 | Mở lần đầu → onboarding → nhập key → chat | **Không có onboarding** | Không có màn chào/3 bước/“Có gì mới”; mở thẳng tab Terminal | Không |
| 2 | Đăng nhập ChatGPT/Google | Có code | ChatGPT PKCE 1455/1457; Google cần `GOOGLE_OAUTH_CLIENT_SECRET`; chưa test thiết bị | Fixture token/loopback trong `verify_protocols.swift` |
| 3 | Agent tạo + chạy file Python | Có code | Tool `write_file` có diff + duyệt; Python chạy qua bridge | Fixture checkpoint/context; chưa E2E |
| 4 | Terminal `pkg install` + chạy lệnh | Có code | Phụ thuộc PyPI/mạng; `pkg doctor` chẩn đoán tầng | `verify_static.py` chạy harness Python host |
| 5 | SSH vào Linux + `apt` | **Không thể** | Không có SSH client; `apt` cần môi trường Linux mà image không tải được (§7 AD-D01) | `test_router.sh` chỉ test chọn engine |
| 6 | Vault + app Tệp | Có code | `fileImporter` copy vào workspace; không lưu security-scoped bookmark cho thư mục ngoài | Không |
| 7 | `git clone` / commit | **Clone không hỗ trợ** | `LocalGitService` từ chối subcommand lạ (`LocalGitService.swift:72-73`); commit là snapshot `.agentgit` | Không |
| 8 | Xuất nhật ký lỗi | Có code | `exportDiagnosticsZip` gồm telemetry, diagnostics, crash, metrics; **không lọc secret** | Không |

## 7. Sổ lỗi

Mức: **P0** crash/mất dữ liệu/không dùng được; **P1** sai chức năng/giao diện rõ; **P2** đánh bóng.

### 7.1 P0

| ID | Vị trí | Hiện tượng / tái hiện | Bằng chứng |
|---|---|---|---|
| AD-D01 | `LinuxEnvironmentManager.swift:41,107-127`; `LinuxEnvironmentsView.swift:219` | Mở Công cụ → Môi trường Linux: danh mục rỗng, bấm tải lại nhận 404 nên **không tạo được môi trường nào**; do đó `apt`/`apk`/gcc/git trong Alpine đều không dùng được. Nguyên nhân: release `linux-images-v1` chưa tồn tại, `Resources/environments.json` không được nhúng, workflow `build-linux-images.yml` chưa push. | `gh release view linux-images-v1` → not found; `gh run list --workflow build-linux-images.yml` → 404; `find Resources -name environments.json` → rỗng; `project.yml:38-50` không khai báo file này; bản cục bộ `build/linux-images/environments.json` còn dùng URL tương đối (chỉ tuyệt đối khi build có `BASE_URL`) |

### 7.2 P1

| ID | Vị trí | Hiện tượng / tái hiện | Bằng chứng |
|---|---|---|---|
| AD-A01 | `Info.plist:80-81`, `AgentDeckApp.swift:23` | Đặt máy ở chế độ Sáng, mở app: toàn bộ giao diện vẫn tối. | Hai nơi ép tối; `preferredColorScheme` thắng cả plist |
| AD-A02 | `DeckAppearance.swift:3-20,38-56` | Kể cả bỏ ép tối, 5 theme đều là palette tối; không có màu semantic hệ thống; nền/nhãn không đổi theo Light/Dark. | Hex cứng trong `colors`; `border = Color.white.opacity(0.08)` |
| AD-A03 | `Info.plist:57-58`; `RootTabView.swift:14-30` | iPad: không có sidebar/`sidebarAdaptable`; Stage Manager không mở được cửa sổ thứ hai; Split View chỉ là một scene co giãn. | `UIApplicationSupportsMultipleScenes=false`; grep `NavigationSplitView|sidebarAdaptable|horizontalSizeClass` = 0 |
| AD-A04 | `DeckAppearance.swift:87-107` | iOS 26 không dùng Liquid Glass: `DeckSurface` là dead code, không view nào áp. | grep `DeckSurface` chỉ thấy khai báo |
| AD-A05 | `AppContainer.swift:102-130`; `WorkspaceStore.swift:254-283` | Không có schema version/migration. Đổi cấu trúc `providers.json/sessions.json/agents.json` sẽ decode fail và **im lặng rơi về defaults**, mất dữ liệu người dùng. | `loadJSON(...) ?? builtInDefaults`; không có `schemaVersion` |
| AD-A06 | 29 chỗ `.font(.system(size:))`, `TerminalView.swift:195`, `WebStudioView.swift:500` | Dynamic Type AX3/AX5: nhiều chữ không scale, pill phím cao cố định 30pt, console cao 120pt → cắt chữ/lệch hàng. | Danh sách đầy đủ trong mã; không có `.minimumScaleFactor` |
| AD-B01 | toàn bộ `Sources/` | Không có onboarding 3 bước, không có “Có gì mới”. Người mở lần đầu thấy terminal trống + workspace mẫu. | grep `onboarding|welcome|Có gì mới` = 0 |
| AD-B02 | `VisionOCRView.swift:89`, `FileInspectorViews.swift:127,340,371` | Chỉ 2 màn dùng `ContentUnavailableView`; **9 màn thiếu cả ba trạng thái chuẩn** (trống/đang tải/lỗi): Workbench, SystemSettings, CapabilityMatrix, BlackoutCamera, AudioStudio, NetCryptoLab, WebStudio, CommandPalette, VaultCodeEditor. | grep `ContentUnavailableView` = 4 |
| AD-B03 | `AgentConsoleView.swift:634-666`; `DeckMarkdown.swift:33-37` | Chat thiếu Tạo lại, Sửa, Chia sẻ tin nhắn, nút cuộn xuống cuối và haptic. **Đã có** sao chép tin nhắn/tool và copy+chạy khối code. | Đọc mã; `PhotosPicker` có (`:424`) |
| AD-B04 | `TerminalView.swift:156-183` | Thiếu phím Esc, ←, →; không có nhiều tab/phiên; không chụm để đổi cỡ chữ. | `DeckAppearance.swift:69-74` chỉ có 8 macro; grep `Magnification` = 0 |
| AD-C01 | nhiều file (xem §5) | Không có client chung → timeout/retry/ATS không thống nhất; `waitsForConnectivity` không đặt. | 15+ `URLSession` khởi tạo rải rác |
| AD-C02 | `AgentRuntime.swift:38-39,294` | Stream treo (TCP sống, không có byte) kéo dài tới 300 s; không có idle 60 s. | Không có timer idle |
| AD-C03 | `AgentRuntime.swift:368-380` | Đã stream được nửa câu, mạng đứt → tự gửi lại request, UI nhận `onStream("")` rồi text mới; có thể lặp/trùng nội dung. Trái yêu cầu “không tự retry khi đã nhận một phần stream”. | `.interruptedStream` → `delay = nil` → retry |
| AD-C04 | `AgentRuntime.swift:370` | 500/504 không retry (chỉ 429/502/503). | Mảng `[429, 502, 503]` |
| AD-C05 | `AgentRuntime.swift:391` | `Retry-After` dạng HTTP-date bị bỏ qua → backoff mũ thay vì đúng hạn. | `.flatMap(Double.init)` |
| AD-C06 | `AgentStreaming.swift:90` | Lỗi provider chỉ hiện “Nhà cung cấp dừng sinh nội dung (stream error)”; mất mã lỗi/thông điệp gốc. | `if event["error"] is [String: Any]` |
| AD-C07 | toàn bộ `Sources/` | Không có `NWPathMonitor`, không banner “Mất kết nối”, không tự nối lại. | grep = 0 |
| AD-C08 | `SystemSettingsView.swift:322-334`; `NetCryptoLabView.swift:39-59` | Không phát hiện Local Network bị từ chối; không deep-link Cài đặt; “Kiểm tra kết nối” chỉ kiểm tra endpoint. | Không có API authorization |
| AD-C09 | `AuthKit.swift:72-81` | Refresh lỗi bị nuốt, trả token hết hạn; UI không chuyển “Hết hạn, đăng nhập lại”. | `try? await refresh(...)` rồi trả token cũ |
| AD-C10 | `CapabilityMatrixView.swift:64-68` | Không có SSH client/keepalive/reconnect sau nền; chỉ HTTPS Bridge. Hành trình 5 không thể. | `project.yml` không có libssh2/Citadel |
| AD-C11 | `AgentRuntime.swift:516-533` | Agent xong khi app ở nền không có thông báo cục bộ; người dùng phải mở lại app để biết. | grep `UNUserNotificationCenter` = 0 |
| AD-C12 | `LinuxEnvironmentManager.swift:455-458` | App bị kill giữa lúc tải image: identifier ngẫu nhiên + không có `handleEventsForBackgroundURLSession` → launch event không gắn lại, tải treo/mất tiến độ. | Background config + grep = 0 |
| AD-D02 | `LocalGitService.swift:72-73` | `git clone` báo “unsupported subcommand”; hành trình 7 chỉ làm được commit cục bộ. | Đọc mã |
| AD-D04 | `TermuxShellEngine.swift:276-281,507-539` | Không có test tự động cho từng lệnh trong `help`; lệnh phụ thuộc image/ios_system chưa có test. | Chỉ `test_router.sh` |
| AD-D06 | `BlackoutCameraView.swift:156,170-174,266` | Màn hình ghi “Phím âm lượng bật/tắt ghi”, nhưng mã chỉ bắt sự kiện Camera Control (`.onCameraCaptureEvent`); bấm phím âm lượng **không** ghi. | Không có observer volume nào |
| AD-F01 | `SystemSettingsView.swift` (không có mục) | Không có Sao lưu/Khôi phục, không có “Xóa toàn bộ dữ liệu & tài khoản”. | grep `backup|eraseAll|Xóa toàn bộ` = 0 |
| AD-F02 | `AuditLogger.swift:16,29-30`; `AgentRuntime.swift:264`; `ToolRegistry.swift:578,873-878` | Nhật ký/audit/ZIP chẩn đoán có thể chứa output lệnh và args (token, `Bearer`, `sk-`, `AIza`) mà không lọc. | Không có hàm redaction |
| AD-G01 | 148 literal UI tiếng Anh | Ví dụ: “Running offline Apple Vision OCR (VN/EN)…”, “Send to Agent”, “Save to Workspace”, “Record Microphone”, “Done”, “Wake UI”, “Cannot inspect file”. | Quét heuristic `Text/Button/Label(...)` ASCII |
| AD-G02 | toàn bộ `Resources/` | Không có `Localizable.xcstrings`/`InfoPlist.xcstrings`; không thể dịch sang ngôn ngữ khác, không có ngôn ngữ phát triển chuẩn. | find = 0 |
| AD-G03 | `scripts/verify_static.py` | Không có `check_strings.py`; CI không fail khi còn chuỗi tiếng Anh. | Script hiện chỉ kiểm plist/AST/secret |
| AD-T01 | `project.yml`; `.github/workflows/build-ipa.yml:92-116` | Không có test target, URLProtocol stub, snapshot, XCUITest; CI chỉ build + verify tĩnh. | `project.yml` chỉ app target; không có `xcodebuild test` |
| AD-T03 | CI | Không chạy simulator iOS 18/26; không có ảnh chụp nào. | `xcrun simctl list runtimes` không được gọi |
| AD-T04 | `docs/` | Không có `QA-CHECKLIST.md` cho người dùng. | `ls docs` |
| AD-T05 | CI artifacts | Không có artifact ảnh snapshot. | Không có job snapshot |

### 7.3 P2

| ID | Vị trí | Hiện tượng | Bằng chứng |
|---|---|---|---|
| AD-A07 | `Info.plist:62-65`; `Assets.xcassets/AccentColor.colorset` | Launch screen dùng AccentColor (xanh) làm nền → nháy xanh trước khi vào app tối. | `UILaunchScreen.UIColorName = AccentColor`; asset một màu |
| AD-A08 | `WebStudioView.swift:290-382`; `TerminalView.swift:98-101`; `DiagnosticsCenterView.swift:52-55`; `LinuxEnvironmentsView.swift:42-44,205-207,342-350`; `WorkspaceVaultView.swift:229-232,351-357`; `CommandPaletteView.swift:82-86` | Nút icon không có `.accessibilityLabel` → VoiceOver đọc “button”. | Danh sách đầy đủ từ rà soát |
| AD-A09 | `RootTabView.swift:31` | `.tint(appearance.accent)` áp lên cả TabView (không phải màu hệ thống) → tab bar lệch tông ở Light/iOS 26. | Đọc mã |
| AD-A10 | toàn bộ `Sources/` | Không xử lý `accessibilityReduceMotion`; glass có xử lý Reduce Transparency. | grep = 0 |
| AD-B05 | `WorkbenchView.swift:160` | Mục “Tệp tin Filza” dùng tên app bên thứ ba, gây hiểu nhầm. | Đọc mã |
| AD-B06 | 18/19 sheet | Chỉ 1 sheet có detent; các sheet chọn file/nhập liệu chiếm toàn màn hình. | `LinuxEnvironmentsView.swift:103` là ngoại lệ |
| AD-B07 | `CodePresentation.swift:45-142`; `SystemSettingsView.swift:555-558`; `BlackoutCameraView.swift:245-259`… | Màu hardcode ngoài `DeckTheme` (syntax, ANSI, diff, icon, camera). | Danh sách đầy đủ từ rà soát |
| AD-B08 | `DeckAppearance.swift:57` | Thang khoảng cách chỉ 8/15, không phải 4/8/12/16/24. | Đọc mã |
| AD-B09 | `VaultCodeEditor.swift:11` | Editor nhận tham số `language` nhưng không đọc → không tô màu theo ngôn ngữ dù UI ngữ cảnh gợi ý. | Property không được dùng sau init |
| AD-B10 | `TerminalView.swift:326-331,405,528,536` | Theme chỉ đổi nền/chữ/caret; màu ANSI và prompt vẫn cyan cứng, không theo `DeckTheme`. | Đọc mã |
| AD-D08 | `PythonRuntimeService.swift:44`; `SystemSettingsView.swift:110` | Dòng trạng thái luôn báo CPython đã nhúng, kể cả khi framework không tải được. | `var isCompiledIn: Bool { true }` |
| AD-D05 | `IshBridge.c` (nhánh stub) | Build không có iSH: lỗi hiện “Không khởi động được iSH (mã -38)” thay vì “bản build chưa có engine”. | `IshBridge.c:tail` trả `-ENOSYS`; `IshEngine.swift:46` |
| AD-D07 | `WorkspaceVaultView.swift:60,128` | Nhập file copy vào workspace; không lưu bookmark nên không mở lại thư mục ngoài sau khi khởi động. | Không có `bookmarkData` |
| AD-E01 | toàn bộ `Sources/` | Không có `OSSignposter`; không có số đo khởi động/khung hình. | grep = 0 |
| AD-E02 | `WorkbenchView.swift:38`; `PythonRuntimeService.swift:144-207` | `pipList()`/`consoleScripts()` đọc đĩa đồng bộ trong body/completion → jank khi nhiều gói. | Đọc mã |
| AD-E03 | toàn bộ `Sources/` | Không có xử lý memory warning; scrollback terminal đã giới hạn 800 dòng (đạt). | `TermuxShellEngine.swift:324-331` |
| AD-F03 | `DiagnosticsStore.swift:140-178` | ZIP chẩn đoán không giới hạn “500 dòng log cuối” và không lọc secret; chỉ giới hạn 25 MB. | Đọc mã |
| AD-G04 | `docs/` | Không có `GLOSSARY.md`; thuật ngữ trộn “Trợ lý AI/Agent”, “Tệp tin/Files”. | `ls docs` |
| AD-G05 | `TermuxShellEngine.swift:593-594` | `ls -l` định dạng `MM-dd HH:mm`, không theo `vi_VN`. | `DateFormatter` không set locale |
| AD-T02 | `scripts/verify_static.py` | Không chặn `UIUserInterfaceStyle`, màu hardcode ngoài `DeckTheme`, `NavigationStack` lồng, chuỗi tiếng Anh. | Đọc script |
| AD-T06 | `scripts/verify_static.py:36` | Assert cứng `MARKETING_VERSION: "0.3.0"` → phải sửa khi lên 0.4.0. | `assert 'MARKETING_VERSION: "0.3.0"'` in settings |

## 8. Khoảng trống kiểm chứng tự động

| Hạng mục yêu cầu §5 | Hiện có | Thiếu |
|---|---|---|
| Snapshot mọi màn × 3 thiết bị × sáng/tối × 2 cỡ chữ | Không | Toàn bộ |
| XCUITest 8 hành trình + `XCTAttachment` | Không | Toàn bộ |
| Test simulator iOS 18 và 26 | Không | Toàn bộ |
| `URLProtocol` stub cho provider/stream/429/Retry-After | Không | Toàn bộ |
| `verify_static.py` chặn màu/`UIUserInterfaceStyle`/chuỗi Anh/NavigationStack lồng | Không | Toàn bộ |
| Test từng lệnh `help` | Chỉ router | Phần lớn |
| Test migration dữ liệu | Không | Toàn bộ |

## 9. Kế hoạch sửa v0.4.0 (thứ tự đề xuất)

1. **Gỡ chặn P0 trước khi làm giao diện:** commit working tree v0.3.0 → push `build-linux-images.yml` →
   chạy workflow để có release `linux-images-v1` + `environments.json`; thêm bước CI nhúng manifest hoặc
   tải lúc mở màn hình. Không có bước này thì mọi workstream khác không kiểm chứng được `apt`/SSH image.
2. **A:** bỏ `preferredColorScheme`, bỏ khóa plist, thêm theme semantic + Light; iPad sidebar/multi-scene;
   Dynamic Type; accessibility label; launch screen.
3. **C:** tạo `NetworkClient` (timeout 15/60, idle stream, retry có điều kiện, `Retry-After` cả HTTP-date,
   không retry sau partial), `NWPathMonitor`, map lỗi provider, refresh OAuth có trạng thái, background
   session đúng cách, thông báo cục bộ.
4. **B/D:** onboarding, 4 trạng thái, chat/terminal gaps, ẩn/xóa nút giả, test lệnh `help`, git clone rõ lý do.
5. **F/G:** schema + migration + backup/restore/wipe, redaction, String Catalog + `check_strings.py`.
6. **E/T:** signpost, đo khởi động, snapshot/XCUITest, `QA-CHECKLIST.md`, iOS 18/26 simulator.

## 10. Tiêu chí hoàn thành v0.4.0 (theo prompt)

- 0 P0, 0 P1 mở; 8/8 XCUITest đạt; ảnh snapshot đã được người thực hiện xem; CI xanh.
- Mỗi workstream ≥ 1 commit kèm nguồn tham chiếu pattern.
- Mọi tuyên bố “đã sửa giao diện” phải có ảnh từ CI; mọi tuyên bố “chạy trên iPhone” phải có log thiết bị.

## 11. Những gì tài liệu này KHÔNG chứng minh

- Không chứng minh app build/link được trên macOS (chỉ parse 70 file Swift trên Linux).
- Không chứng minh bất kỳ luồng nào chạy trên iPhone/iPad/simulator.
- Không có ảnh chụp trước/sau; không có số đo khởi động, bộ nhớ, khung hình.
- Không kiểm chứng OAuth/stream/mạng thật với tài khoản người dùng.

## 12. Trạng thái khắc phục (cập nhật sau audit)

Trạng thái **“đã sửa mã”** nghĩa là thay đổi đã nằm trong commit; **chưa** có nghĩa là chưa được build/ảnh
chụp/thiết bị xác nhận. Không mục nào ở đây được coi là “đã đạt”.

| ID | Trạng thái | Ghi chú |
|---|---|---|
| AD-D01 | **Hạ tầng đã gỡ** | release `linux-images-v1` + manifest HTTP 200, SHA-256 khớp; app vẫn cần build mới để dùng |
| AD-A01, AD-A02 | Đã sửa mã | bỏ khóa plist + `preferredColorScheme`; Light dùng màu semantic |
| AD-A03 | Một phần | đã bật `.sidebarAdaptable`; đa cửa sổ (`MultipleScenes`) vẫn `false` |
| AD-A04 | Đã sửa mã | `DeckSurface` áp cho composer; toggle Liquid Glass có tác dụng |
| AD-A05 | Một phần | ghi `Config/schema.json`, sao lưu JSON hỏng trước khi fallback; chưa có migration test |
| AD-A06 | Một phần | key pill dùng `minHeight`; còn nhiều font cố định |
| AD-A08 | Phần lớn | đã thêm nhãn cho các nút icon chính; cần rà VoiceOver trên máy |
| AD-B01 | Đã sửa mã | onboarding 3 bước, có “Bỏ qua” |
| AD-B05 | Đã sửa mã | đổi “Tệp tin Filza” → “Tệp tin” |
| AD-B09, AD-B10 | Chưa | editor chưa dùng `language`; terminal chưa remap ANSI |
| AD-C01 | Một phần | có `ConnectivityMonitor`; chưa gom mọi chỗ về một `NetworkClient` |
| AD-C02 | Đã sửa mã | request timeout 60 s = idle stream |
| AD-C03, AD-C04, AD-C05, AD-C06, AD-C09 | Đã sửa mã | không replay sau partial; retry 500/504; HTTP-date; map lỗi; refresh báo hết hạn |
| AD-C07 | Một phần | banner mất kết nối + tự cập nhật; chưa có hàng đợi gửi lại |
| AD-C10, AD-C11, AD-C12 | Chưa | SSH native, thông báo cục bộ, `handleEventsForBackgroundURLSession` |
| AD-D02 | Chưa | `git clone` vẫn bị từ chối có chủ đích |
| AD-D06 | Đã sửa mã | bỏ tuyên bố “phím âm lượng”, nêu đúng Camera Control |
| AD-F01 | Một phần | đã có schema + backup; chưa có nút Sao lưu/Khôi phục/Xóa toàn bộ |
| AD-F02 | Đã sửa mã | `SecretRedactor` lọc key/token trước khi ghi audit/diagnostics |
| AD-G01, AD-G03 | Đã sửa mã | 0 chuỗi UI tiếng Anh; `check_strings.py --strict` chạy trong CI |
| AD-G02, AD-G04 | Một phần | có `docs/GLOSSARY.md`; chưa có String Catalog đầy đủ |
| AD-T01, AD-T03, AD-T05 | Chưa | chưa có test target/snapshot/XCUITest/iOS 18–26 simulator |
| AD-T04 | Đã có tài liệu | `docs/QA-CHECKLIST.md` 40 bước; người dùng chạy trên iPhone |

Bằng chứng build hiện tại: xem các run `48794092213` (image Linux, success) và run build iOS gần nhất trong
`gh run list --repo lorizenn-2710/AgentDeck-iOS`. Chỉ khi run iOS xanh mới được coi là “biên dịch/link được”.

