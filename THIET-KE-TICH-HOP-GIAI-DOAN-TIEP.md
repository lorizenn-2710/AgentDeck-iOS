# AgentDeck-iOS v3 · Thiết kế tích hợp giai đoạn tiếp theo

Đối chiếu upstream ngày 2026-12-07. Thiết kế giữ 5 tab v3, đặt Terminal và PTY trong Terminal, các công cụ quản trị trong Workbench, và giữ Cmd+P theo mã hiện tại. Cơ sở trong repo gồm [nghiên cứu kiến trúc](NGHIEN-CUU-KIEN-TRUC-CHUAN.md), [lộ trình](LO-TRINH-SUPER-APP-IOS27.md), [hệ sinh thái công cụ](HE-SINH-THAI-CONG-CU-TOAN-DIEN.md) và [design system](DESIGN-SYSTEM-IOS27.md). Các số dung lượng trong tài liệu cũ là ước tính. Ref và manifest dưới đây được kiểm tra trực tiếp từ upstream.

| Khối | Ref đã xác minh | Yêu cầu trong manifest | Ngân sách tăng IPA nén |
| --- | --- | --- | --- |
| SwiftTerm | [v1.99.5](https://github.com/migueldeicaza/SwiftTerm/releases/tag/v1.99.5), ec2cb009ad72ff56ef7046c5977278ea674f4f85 | Swift tools 6.2, iOS 14. Có plugin build-info và graphics dependencies theo platform. | ≤4 MiB |
| Citadel | [0.12.1](https://github.com/orlandos-nl/Citadel/releases/tag/0.12.1), ae8562f895de06ccb86fdb1cbb65fd99c8976e12 | Swift tools 5.9, iOS 17. Fork NIO SSH Wellz26 0.3.4..<0.4.0, SwiftNIO ≥2.81, Swift Crypto ≥3.12.3, BigInt và SwiftLog. | ≤9 MiB |
| WasmKit | [0.5.1](https://github.com/swiftwasm/WasmKit/releases/tag/0.5.1), b6272c1b4ce19c32adefa6ea2a487665d7d1d000 | Swift tools 6.3, iOS 18. Dùng products WasmKit và WasmKitWASI. | ≤12 MiB, mô-đun tải riêng |
| RAG | [SQLite FTS5](https://sqlite.org/fts5.html), [NaturalLanguage](https://developer.apple.com/documentation/naturallanguage/nlembedding) | API hệ thống. Probe FTS5 và embedding revision trên thiết bị. | 0 MiB model/package kèm IPA, ≤1 MiB mã |
| Zsign | [Gitlink trong Feather](https://github.com/khcrysalis/Feather/tree/2cdc50c712033ab0f5079d02daaf4cf89c2f5a8d) c4ba9da4283031c07efa03bce42c4b8602d22e73, [manifest](https://raw.githubusercontent.com/khcrysalis/Zsign-Package/c4ba9da4283031c07efa03bce42c4b8602d22e73/Package.swift) | Swift tools 5.8, iOS 12, C++17, ObjC++ và OpenSSL ≥3.3.3001. Chưa xác minh tag SPM của fork. | ≤14 MiB cho biến thể Signer |

Các ngưỡng là budget đề xuất, chưa có delta size từ build ứng dụng. Chọn Xcode 26.6 (Swift 6.3) và 27.x (Swift 6.4) cho PR WasmKit. Xcode 26.0 dùng Swift 6.2, thấp hơn yêu cầu của WasmKit 0.5.1. Để tiếp tục hỗ trợ Xcode 26.0 ở nhánh build có WasmKit, cần xác minh một ref có manifest Swift 6.2 cùng fuel, deadline và các bản vá cần thiết. [Ma trận Apple SDK](https://developer.apple.com/xcode/system-requirements/).

Fixture Ubuntu dùng CPython arm64 và bố cục nhúng thực, với executable C tối giản do Clang/LLD tạo, nặng **21.479.420 byte nén** và **71.025.020 byte giải nén**. Đã kiểm ZIP và 68 framework extension. Đây là số đo payload Python, thiếu mã Swift của app và asset đã qua Xcode. Khi PR 0 tạo được IPA thật, dùng IPA đó làm baseline cho các delta. [Chi tiết audit](AUDIT.md).

Đo trước/sau bằng build Release arm64 trên cùng Xcode, bundle ID, flags strip, CPython và phương pháp zip. Báo số byte IPA, số byte giải nén, phần native và dữ liệu. Đo riêng download WASI và dung lượng index sau cài. ZIP OpenSSL 3.3.3001 công bố 38.024.420 byte cho artifact XCFramework đa nền tảng. Delta arm64 cần được đo từ bản app link thật. [Asset OpenSSL](https://github.com/krzyzanowskim/OpenSSL/releases/tag/3.3.3001).

## 1. SwiftTerm

Bọc SwiftTerm.TerminalView UIKit qua UIViewRepresentable. Coordinator giữ delegate, phiên render và hàng đợi byte có giới hạn. Đưa batch output qua **feed(byteArray:)**. Xử lý **send(source:data:)** và **sizeChanged(source:newCols:newRows:)** cho PTY. SwiftUI update đổi theme/font và focus, còn luồng byte có cursor tiêu thụ riêng để tránh phát lại khi render. Tháo delegate và huỷ subscription trong dismantle. Giữ TermuxShellEngine, history và local REPL. Local shell nhận dòng hoàn chỉnh, còn SSH PTY nhận keystroke và bracketed paste theo phiên. [SwiftTerm tại tag](https://github.com/migueldeicaza/SwiftTerm/tree/v1.99.5/Sources/SwiftTerm).

Giữ ExtraKeyStorage, selection, Copy/Paste và nhập tiếng Việt. Ctrl+C đi tới tác vụ local hoặc PTY đang chọn. Với clipboard do output terminal yêu cầu, chỉ ghi sau thao tác chấp thuận. Kiểm thử Escape, Tab, phím mũi tên, đóng/mở bàn phím, resize, ANSI 24-bit, iPhone SE và iPad. Giữ 5 theme cho chrome và màu mặc định của Terminal. Lockfile, plugin build-tool và các phiên bản transitive cần được kiểm trong PR.

## 2. Citadel, SSH và SFTP

API tại tag có **SSHClient.withPTY**, **openSFTP**, **executeCommandStream**, **executeCommandPair** và **SSHAuthenticationMethod.ed25519**. Host profile gồm ID, host/port, username, fingerprint đã xác nhận và ID Keychain. Lưu Ed25519 dạng Keychain ThisDeviceOnly với chính sách xác thực do người dùng chọn. Secure Enclave CryptoKit chỉ cung cấp NIST P-256. Dùng trustedKeys hoặc verifier chặt tương đương, dừng kết nối khi host key đổi và cho phép người dùng xác thực fingerprint theo nguồn độc lập. [Citadel 0.12.1](https://github.com/orlandos-nl/Citadel/tree/0.12.1/Sources/Citadel), [Secure Enclave](https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave).

Mở PTY bằng UI hoặc CLI do người dùng điều khiển. SFTP duyệt theo thư mục, stream với quota và xác nhận ghi đè. Đóng channel trước session. Giới hạn thời gian connect, idle, stdout/stderr và số channel, giữ exit status/signal. Hủy phía client xác nhận channel đã đóng. Một lệnh đã nhận trên host vẫn có thể hoàn tất.

Agent **ssh_exec** nhận hostProfileID, actionID và tham số đánh kiểu cho action do người dùng cấu hình, ví dụ build/test dự án trên host đã đăng ký. Approval bắt buộc từng lần với fingerprint, user, action, working directory và tham số. Từ chối hostname mới, lệnh tùy ý và secrets từ model. Sau mất mạng hoặc force-quit khi đang execute, báo kết quả chưa xác định cho tool-call tương ứng và yêu cầu kiểm tra trên host trước khi thử lại. Test với SSH fixture do team sở hữu, gồm host key sai, Ctrl+C, giới hạn output, status khác 0 và từ chối approval.

## 3. WasmKit và WASI OTA

WasmKit 0.5.1 là trình thông dịch và có shim C **_CWasmKit**. Mỗi invocation dùng Engine/Store riêng, bật **EngineConfiguration.fuelMetering** và **epochInterruption**. Đặt **Store.fuel** và **ResourceLimiter** cho memory/table, chặn import hay số lượng memory/table ngoài profile trước instantiate. Dùng **Store.setEpochDeadline(ticksBeyondCurrent:)** và **engine.epochTicker.increment()** cho timeout và Ctrl+C. Host imports có deadline và hủy riêng. Đo parse, translate và instantiate riêng vì fuel áp dụng ở giai đoạn thực thi guest. Test vòng lặp cô lập và assert worker dừng trước job kế tiếp. [Engine](https://github.com/swiftwasm/WasmKit/blob/0.5.1/Sources/WasmKit/Engine.swift), [Store](https://github.com/swiftwasm/WasmKit/blob/0.5.1/Sources/WasmKit/Execution/Store.swift), [ResourceLimiter](https://github.com/swiftwasm/WasmKit/blob/0.5.1/Sources/WasmKit/ResourceLimiter.swift).

Khởi điểm WASI Preview 1, single-thread, một job đồng thời, 64 MiB linear memory, 2 MiB output, 10 giây cho jq/rg và scratch 32 MiB. Preopen thư mục được chọn chỉ đọc và scratch ghi riêng, với quota, kiểm tra đường dẫn/symlink và danh sách imports. Không truyền secret, môi trường app hoặc mạng vào guest. Manifest OTA gồm ABI, byte size, SHA-256, URL HTTPS thuộc allowlist và chữ ký của dự án. Verify staging rồi cập nhật nguyên tử, giữ một bản rollback. Kiểm thử airplane mode sau khi tải.

Build reproducible jq.wasm và rg.wasm. rg cần cấu hình single-thread và test API filesystem. Cho Clang một spike riêng. Native WASI SDK trên máy build dùng để tạo guest và sysroot. Artifact Clang chạy trong WasmKit cần ABI/imports tương thích, wasi-libc, compiler-rt, headers và linker. Đầu tiên compile C thành object, chạy linker như invocation riêng, rồi chạy _start của kết quả. Xác minh driver không cần process spawn và chỉ nâng RAM sau profiling. [WASI SDK](https://github.com/WebAssembly/wasi-sdk), [đối chiếu Clang hướng WASI](https://github.com/live-codes/clang-wasm).

Kiểm tra điều khoản cho từng kênh phát hành trước khi bật OTA. App Store Review 2.5.2 áp dụng cho code tải thêm. Điều kiện cho code thông dịch còn phụ thuộc thay đổi chức năng và kênh phân phối. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/), [Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/).

## 4. Local RAG

Tạo index ở Application Support. Một actor sở hữu writer và WAL của index riêng. Probe bằng việc tạo thử FTS5 virtual table trong :memory:. Dùng unicode61, BM25, và thêm cột chứa camelCase, snake_case và path đã phân tách. Chunk code giữ path/dòng và hash nội dung. Update các đoạn đổi, xóa entry của file bị xóa và root mất quyền. Exclude symlink, credentials, binary, media và vendor. Khi thiếu FTS5, dùng tìm tên và từ khóa có giới hạn. [SQLite FTS5](https://sqlite.org/fts5.html).

Rerank tối đa 40 ứng viên BM25 bằng NLEmbedding.sentenceEmbedding(for:). Probe ngôn ngữ, revision và dimension nơi runtime. Lưu revision để rebuild khi nâng OS. Fallback BM25 cho ngôn ngữ không có model hoặc truy vấn nhiều code identifiers. Budget index khởi điểm 64 MiB, update theo đợt ở utility priority. [NLEmbedding](https://developer.apple.com/documentation/naturallanguage/nlembedding).

Tool **search_workspace** của codex/agy trả path, dòng và trích đoạn với trần 1.800 token ước tính. Index và ranking chạy cục bộ. Trích đoạn trả về model cùng điều kiện như read_file. Đo top-5 recall, p95 indexing, RAM, kích thước SQLite và tổng token trên cùng corpus Swift/Python có truy vấn Việt/Anh.

## 5. IPA Signer và provisioning

Thiết kế thử trên IPA do người dùng sở hữu. PKCS#12 (.p12) chứa private key, chứng chỉ và có thể kèm chain. Mobileprovision là CMS do Apple ký, ràng buộc App ID/team, chứng chỉ, hạn, thiết bị hoặc phạm vi phân phối và entitlements. Xác minh khóa, cert và profile khớp trước khi ký. Ký nested code trước app chính, gắn profile đúng bundle, kiểm CodeDirectory và resource seal trước khi xuất bản sao. Xử lý archive ở staging có quota và chặn entry thoát thư mục. Private key/mật khẩu không được đưa vào Workspace, log, prompt hay manifest. [Apple TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles), [Apple TN3161](https://developer.apple.com/documentation/technotes/tn3161-inside-code-signing-certificates/).

Tùy chọn thêm dylib của upstream sửa bundle và load command của Mach-O, làm mất hiệu lực chữ ký cũ. Sau đó hệ thống vẫn xác minh mã và provisioning cho toàn bộ nested code. Đánh giá arch, deployment, rpath, chỗ cho load command và library validation trên app fixture do team xây. Ưu tiên link framework khi build. Gate thao tác ký/xuất/cài bằng UI có xác nhận. Kiểm tra xung đột symbol và kích thước OpenSSL so với CPython đã nhúng. [Feather SigningHandler](https://github.com/khcrysalis/Feather/blob/2cdc50c712033ab0f5079d02daaf4cf89c2f5a8d/Feather/Utilities/Handlers/SigningHandler.swift).

**itms-services://** giao cài đặt qua manifest cho iOS. Loopback HTTPS cần hostname đúng chứng chỉ, chain được thiết bị tin cậy và tài nguyên còn sẵn lúc hệ thống fetch manifest và IPA. Các đường server trong Feather xác minh được từ mã, còn kết quả cài với từng profile trên iOS 26/27 cần thử thiết bị. OTA in-house theo tài liệu Apple yêu cầu loại phân phối phù hợp. Không dùng chứng chỉ chia sẻ hoặc bỏ TLS verification. [Feather TLS](https://github.com/khcrysalis/Feather/blob/2cdc50c712033ab0f5079d02daaf4cf89c2f5a8d/Feather/Backend/Server/ServerInstaller%2BTLS.swift), [Apple deployment](https://support.apple.com/en-bn/guide/deployment/depce7cefc4d/web).

Personal Team có hạn 7 ngày cho provisioning, tối đa 10 App ID, 3 thiết bị đăng ký và 3 app trên mỗi thiết bị. Chứng thực đường cài phát triển bằng Xcode + Developer Mode trước. Tách spike OTA thành ma trận chứng chỉ/profile, iOS 26 và iOS 27, trạng thái TLS/trust và thời điểm app chuyển nền. [Apple Developer account](https://developer.apple.com/help/account/basics/about-your-developer-account/), [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device).

## Thứ tự PR và điều kiện merge

1. **PR 0 · Mốc v3.** Hai Xcode cùng build iphoneos và iphonesimulator, chạy bundle verifier, lưu bytes/SHA của IPA, smoke CPython và cài Personal Team trên thiết bị. Ghi rõ các OS đã thử.
2. **PR 1 · SwiftTerm.** Thêm renderer dưới feature flag. Qua test ANSI, Extra Keys, tiếng Việt, Copy/Paste, focus và resize trước khi đổi mặc định.
3. **PR 2 · Citadel.** Tách UI SSH/PTY/SFTP khỏi PR expose ssh_exec. Test pin host key, timeout, giới hạn output, checkpoint và deny approval.
4. **PR 3 · RAG.** Probe FTS5/embedding, đo corpus fixture, xác minh thay đổi/xóa file và số token thực.
5. **PR 4 · WasmKit.** Resolve với Swift 6.3+, test OS no-JIT, RAM, Ctrl+C và jq/rg OTA. Clang/sysroot có PR riêng sau fixture compile-link-run.
6. **PR 5 · Signer.** Spike đóng gói và xác minh app fixture, đo OpenSSL, rồi thử cài với provisioning hợp lệ theo từng OS. Đưa OTA vào release khi có kết quả ở đúng kênh phân phối.

Mỗi PR cần bốn tổ hợp build, bundle verifier, test liên quan và delta kích thước trong ngân sách. Kiểm UI trên iPhone SE, iPhone thường, iPad chia màn hình, cỡ chữ accessibility và cả 5 theme. Lưu commit SHA, version Xcode/SDK, bytes IPA và log test. Chưa thêm các SPM trên vào project.yml.
