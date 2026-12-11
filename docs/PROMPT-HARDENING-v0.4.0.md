# PROMPT 2 — KIỂM ĐỊNH & HOÀN THIỆN AgentDeck-iOS → v0.4.0
(Chỉ dùng SAU KHI `docs/PROMPT-UPDATE-v0.2.0.md` (v0.2.0) và `docs/PROMPT-LINUX-ENV-v0.3.0.md` (v0.3.0) đã xong; audit cả môi trường Linux.)

## 0. Vai trò & mục tiêu
Bạn là kỹ sư QA + iOS chính của AgentDeck-iOS (`/home/phuc/Bản tải về/ipa_crack/AgentDeck-iOS`,
repo `lorizenn-2710/AgentDeck-iOS`). v0.2.0 đã thêm shell thật, gói, SSH, AuthKit, Agent loop. Người dùng đánh
giá: giao diện, độ tương thích, chức năng và kết nối **gần như chỗ nào cũng chưa ổn**.

Mục tiêu v0.4.0: **kiểm định có bằng chứng → sửa theo mức ưu tiên → chứng minh bằng ảnh chụp + test tự động**.
Không thêm tính năng mới lớn cho tới khi hết lỗi P0/P1.

Quy trình bắt buộc: (1) đọc báo cáo phase cuối của v0.2.0 + `git log` → (2) Audit, viết
`docs/AUDIT-v0.4.0.md` → (3) sửa theo Workstream A–G, P0 trước → (4) chứng minh bằng CI (test + ảnh) →
(5) viết `docs/QA-CHECKLIST.md` cho người dùng test trên iPhone → (6) phát hành.

## 1. Sự thật đã xác minh (2026-12-11, trước v0.2.0 — kiểm lại nếu file đã đổi)
- `Resources/Info.plist`: `UIUserInterfaceStyle = Dark` → app **ép giao diện tối**, sai HIG, nhãn hệ thống lệch
  màu ở chế độ sáng. Bỏ khóa này; hỗ trợ cả sáng/tối.
- `NSLocalNetworkUsageDescription` (và có thể các `NS*UsageDescription` khác) viết **tiếng Anh** → hộp thoại xin
  quyền tiếng Anh. Phải có bản tiếng Việt (`InfoPlist.xcstrings` hoặc `vi.lproj/InfoPlist.strings`,
  `CFBundleDevelopmentRegion = vi`).
- Đã có: `NSAllowsLocalNetworking`, `NSBonjourServices` (`_ssh._tcp`, `_http._tcp`, `_smb._tcp`),
  `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`, `UIApplicationSupportsMultipleScenes`,
  `UIBackgroundModes = audio`, `TARGETED_DEVICE_FAMILY = 1,2` (iPhone + iPad), `deploymentTarget = 18.0`.
- Lúc viết prompt này AI kia đang ở Phase 0 v0.2.0 (chưa commit: `CrashReporter.swift`,
  `DiagnosticsArchive.swift`, `CrashShim.h/.m`).

## 2. Quy tắc (kế thừa đầy đủ §2 của prompt v0.2.0, thêm)
1. Mọi lỗi trong Audit phải có: màn hình/file:dòng, cách tái hiện, mức P0 (crash/mất dữ liệu/không dùng được),
   P1 (sai chức năng/sai giao diện rõ), P2 (đánh bóng), và bằng chứng (ảnh CI, log, test).
2. **Mọi màn hình phải có ảnh chụp tự động từ CI** (sáng/tối, iPhone nhỏ/lớn, iPad, cỡ chữ lớn) trước và sau khi
   sửa. Không có ảnh = không được ghi “đã sửa giao diện”.
3. Tra cứu app mã nguồn mở thật trước khi thiết kế lại màn hình (§4B). Ghi nguồn vào commit.
4. Không ép màu nền/tint tùy biến lên thanh điều hướng, tab bar, sheet; dùng thành phần hệ thống để iOS 26 tự áp
   Liquid Glass, iOS 18 tự dùng material cũ.

## 3. Audit (bước đầu tiên, xuất `docs/AUDIT-v0.4.0.md`)
- **Bảng kiểm kê tính năng**: mọi tab → màn hình → nút/lệnh → trạng thái `Chạy thật` / `Cần SSH-PC` / `Hỏng` /
  `Giả` → hành động (`Sửa` / `Ẩn` / `Xóa`). Đánh giá giữ hay ẩn các màn ít giá trị: `BlackoutCameraView`,
  `AudioStudioView`, `NetCryptoLabView`, `VisionOCRView`, `WebStudioView`, `CommandPaletteView`.
- **Bảng tương thích**: màn hình × {iPhone SE 3 (375pt), iPhone 16/17, Pro Max, iPad Air (Split View 1/3)} ×
  {sáng, tối} × {cỡ chữ mặc định, AX3} × {iOS 18.x, iOS 26.x}.
- **Bảng kết nối**: provider/kênh × {API key, OAuth, refresh, 401, 429, 5xx, mất mạng giữa stream, đổi Wi-Fi↔4G,
  VPN, IPv6-only, chuyển nền/quay lại}.
- **8 hành trình người dùng chính** (dùng làm XCUITest ở §5): (1) lần đầu mở app → onboarding → nhập key → chat;
  (2) đăng nhập ChatGPT/Google; (3) Agent tạo + chạy file Python; (4) terminal: `pkg install` + chạy lệnh;
  (5) SSH vào máy Linux + `apt`; (6) mở/sửa/lưu file trong Vault + Files app; (7) git clone/commit;
  (8) xuất nhật ký lỗi.

## 4. Workstreams sửa lỗi

### A. Tương thích hệ thống & thiết bị
- iOS 18.0 → 26.x: mọi API mới bọc `if #available(iOS 26, *)` (`.glassEffect`, `tabBarMinimizeBehavior`,
  `FoundationModels`…) kèm nhánh iOS 18 tương đương. Không dùng API deprecated gây cảnh báo.
- iPad: Split View/Slide Over/Stage Manager, nhiều cửa sổ (scene có trạng thái riêng), bàn phím cứng
  (`.keyboardShortcut`, Cmd+K command palette, Cmd+T tab terminal), con trỏ (`.hoverEffect`), sidebar
  (`.tabViewStyle(.sidebarAdaptable)`).
- Xoay ngang iPhone: terminal & editor không vỡ layout; bàn phím không che ô nhập (`safeAreaInset`, scroll tới
  con trỏ).
- Trợ năng: Dynamic Type tới AX5 (không cắt chữ, không `frame(height:)` cứng), VoiceOver nhãn cho mọi nút icon,
  Reduce Motion, Reduce Transparency, Increase Contrast, Bold Text.
- Sideload: không hardcode bundle ID (SideStore/AltStore/Feather đổi ID); Keychain không dùng access group tường
  minh; không dùng App Group/iCloud/Push (cần entitlement). Dữ liệu cũ v0.1.0/v0.2.0 phải migrate được
  (schema version + migration test).
- Bộ nhớ: không khởi tạo Python/ios_system lúc launch (lazy); xử lý `didReceiveMemoryWarning`; giới hạn
  scrollback terminal; ảnh/tệp lớn đọc theo stream.

### B. Giao diện & trải nghiệm
- Tra cứu & áp dụng pattern thật:
  - Chat: `AugustDev/enchanted`, `MacPaw/OpenAI` demo, `ChatGPTSwiftUI` mẫu — bong bóng, khối code có nút Sao chép
    + tô màu (MarkdownUI + `JohnSundell/Splash` hoặc Highlightr), hành động tin nhắn (Sao chép, Tạo lại, Sửa,
    Chia sẻ), đính kèm ảnh/tệp (`PhotosPicker`, `fileImporter`), nút cuộn xuống cuối, nút Dừng, haptic.
  - Terminal: `holzschu/a-shell`, `blinksh/blink`, `ish-app/ish` — hàng phím phụ trên bàn phím (Esc, Ctrl, Tab,
    ↑↓←→, `|`, `~`, `/`, `-`), chụm để đổi cỡ chữ, chọn/sao chép/dán, nhiều tab/phiên, chủ đề màu.
  - Cài đặt/danh sách: `khcrysalis/Feather` — `Form`/`List` `.insetGrouped`, `LabeledContent`, footer giải thích.
  - Editor: Runestone Text Editor — thanh công cụ trên bàn phím, tìm/thay thế, tab file mở.
- Design system một nơi: `DeckTheme` (màu semantic hệ thống, khoảng cách 4/8/12/16/24, bo góc, font
  `.body/.callout/.caption`, SF Symbols). Xóa màu/kích thước hardcode rải rác.
- Mọi màn hình có đủ 4 trạng thái: trống (`ContentUnavailableView` + nút hành động), đang tải, lỗi (nguyên nhân +
  nút Thử lại), có dữ liệu.
- Điều hướng: tối đa 5 tab; tab ít dùng gom vào “Thêm”; mỗi màn có tiêu đề rõ, nút quay lại chuẩn, không lồng
  `NavigationStack` trong `NavigationStack`.
- Onboarding 3 bước + màn “Có gì mới”.

### C. Kết nối & mạng
- Một `NetworkClient` dùng chung: timeout kết nối 15 s, idle stream 60 s; retry backoff mũ cho 429/5xx tôn trọng
  `Retry-After`; hủy được; không retry khi đã nhận một phần stream (trừ khi người dùng bấm Thử lại).
- Bộ phân tích SSE chịu lỗi: `data:` nhiều dòng, comment keep-alive `:`, `[DONE]`, chunk bị cắt giữa UTF-8 /
  giữa JSON, `event:` của Anthropic/OpenAI Responses.
- Ánh xạ lỗi từng provider (OpenAI `error.code`, Gemini `error.status`, Anthropic `error.type`) → câu tiếng Việt
  + gợi ý (sai key, hết hạn mức, model không tồn tại, chặn khu vực, quá dài ngữ cảnh).
- `NWPathMonitor`: banner “Mất kết nối”, tự nối lại khi có mạng; xử lý Wi-Fi↔4G, VPN, IPv6-only (NAT64: không
  dùng IP v4 literal).
- OAuth: refresh token trước khi hết hạn; 401 → refresh → thử lại đúng 1 lần; lỗi refresh → trạng thái “Hết hạn,
  đăng nhập lại”.
- Mạng LAN (Ollama/LM Studio/PC Bridge): hộp xin quyền Local Network tiếng Việt, kích hoạt đúng lúc, phát hiện bị
  từ chối và hướng dẫn mở Cài đặt; nút “Kiểm tra kết nối”.
- SSH: keepalive, tự nối lại sau khi app về nền, giữ phiên bằng `tmux` gợi ý.
- Chạy nền: `beginBackgroundTask` để hoàn tất lượt Agent đang chạy; thông báo cục bộ khi xong.
- Test: `URLProtocol` stub cho mọi provider, gồm stream bị cắt ngẫu nhiên, 429 có `Retry-After`, mất mạng giữa
  chừng.

### D. Chức năng
- Sửa toàn bộ mục `Hỏng`/`Giả` trong bảng kiểm kê, hoặc ẩn/xóa. Không còn nút không phản hồi.
- Terminal: mọi lệnh trong `help` phải chạy được hoặc in rõ lý do; test tự động từng lệnh trong `help`.
- Agent: hủy giữa chừng an toàn, không treo UI khi tool chạy lâu, diff xem trước trước khi ghi file, khôi phục
  phiên sau khi app bị kill.
- Files: tích hợp app Tệp (mở thư mục ngoài bằng security-scoped bookmark, lưu lại quyền), chia sẻ/nhận file
  qua Share Sheet, xuất/nhập workspace `.zip`.

### E. Ổn định & hiệu năng
- Mục tiêu đo được: khởi động lạnh < 2 s tới màn đầu, không hang > 250 ms trên main thread, terminal `cat` file
  5 MB không đơ, chat 1000 tin nhắn cuộn mượt (`LazyVStack`, không tính lại Markdown mỗi frame).
- `OSSignposter` cho các thao tác chính; MetricKit hang/crash diagnostics hiển thị trong màn Chẩn đoán.
- Không còn crash nào trong `CrashReporter` sau chạy toàn bộ XCUITest.

### F. Dữ liệu & bảo mật
- Schema version + migration test; nút “Sao lưu/Khôi phục dữ liệu”; “Xóa toàn bộ dữ liệu & tài khoản”.
- Token/key chỉ trong Keychain; không ghi key vào log/nhật ký lỗi (lọc `sk-`, `AIza`, `Bearer`).
- Face ID khóa app tùy chọn (đã có `NSFaceIDUsageDescription`).

### G. Tiếng Việt
- Chuyển sang String Catalog `Localizable.xcstrings` + `InfoPlist.xcstrings`, ngôn ngữ phát triển `vi`.
- Script `scripts/check_strings.py`: liệt kê chuỗi UI tiếng Anh còn sót trong `Sources/` (trừ thuật ngữ kỹ thuật
  trong danh sách trắng: API, SSH, Python, Git, Token…), CI fail nếu có.
- Định dạng ngày/giờ/số theo `vi_VN`; thuật ngữ thống nhất (một bảng thuật ngữ trong `docs/GLOSSARY.md`).

## 5. Kiểm chứng tự động (bù cho việc không có iPhone)
- `pointfreeco/swift-snapshot-testing`: ảnh mọi màn hình chính × {iPhone SE, iPhone 16 Pro Max, iPad} ×
  {sáng, tối} × {mặc định, AX3}. CI upload ảnh làm artifact; AI tải về (`gh run download`) và **tự xem ảnh** để
  đánh giá giao diện trước khi báo xong.
- XCUITest cho 8 hành trình ở §3 (dùng mock server cho provider), chụp `XCTAttachment` mỗi bước.
- CI chạy test trên simulator iOS 18 và iOS 26 nếu runner có (`xcrun simctl list runtimes`; ghi rõ nếu thiếu).
- Mở rộng `verify_static.py`: chặn màu hardcode ngoài `DeckTheme`, chặn `UIUserInterfaceStyle`, chặn
  `NavigationStack` lồng nhau (heuristic), chặn chuỗi tiếng Anh.

## 6. Kiểm thử trên iPhone thật (người dùng làm)
- Viết `docs/QA-CHECKLIST.md`: 30–40 bước đánh số, mỗi bước ghi thao tác + kết quả mong đợi + ô Đạt/Lỗi, theo 8
  hành trình §3 và bảng tương thích (xoay máy, cỡ chữ lớn, chế độ sáng/tối, mất mạng, về nền).
- Trong app: “Cài đặt → Gửi phản hồi” tạo `.zip` gồm model máy, phiên bản iOS, build, kết quả tự kiểm tra, crash
  log, 500 dòng log cuối (đã lọc secret).
- Mọi lỗi người dùng gửi về → thêm vào Audit với mức ưu tiên → sửa → thêm test hồi quy.

## 7. Phát hành & báo cáo
- Mỗi workstream ≥ 1 commit, CI xanh (build + test + snapshot). Phát hành `v0.4.0` khi: 0 lỗi P0, 0 lỗi P1 mở,
  8/8 XCUITest đạt, ảnh snapshot đã được xem.
```bash
gh workflow run build-ipa.yml --repo lorizenn-2710/AgentDeck-iOS -f release_version=0.4.0 -f publish_release=true
```
- Báo cáo cuối mỗi workstream:
```
WORKSTREAM <A–G>: <tên>
Lỗi đã sửa: <ID audit, P0/P1/P2>
Files: <danh sách>
Nguồn tham chiếu: <owner/repo@tag:path>
Bằng chứng: <CI run id, snapshot artifact, test>
Chưa test trên iPhone: <liệt kê>
Còn mở: <ID + lý do>
```
