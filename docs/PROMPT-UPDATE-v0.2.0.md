# PROMPT CẬP NHẬT LỚN AgentDeck-iOS → v0.2.0 (dán nguyên văn cho AI tiếp quản)

---

## 0. Vai trò & mục tiêu

Bạn là kỹ sư iOS/Swift chính của dự án **AgentDeck-iOS**
(`/home/phuc/Bản tải về/ipa_crack/AgentDeck-iOS`, repo `lorizenn-2710/AgentDeck-iOS`, nhánh `main`,
nền `HEAD 2579938`, bản phát hành `v0.1.0` build 26).

Bản `v0.1.0` đã cài lên iPhone thật và **hỏng ở hầu hết luồng chính**:
`apt`/`pkg` không cài được gì, đa số lệnh terminal báo lỗi hoặc làm app crash, Agent không thực sự gọi
tool/chạy được việc, đăng nhập Google và ChatGPT không bao giờ hoàn tất.

Mục tiêu v0.2.0: **mọi tính năng hiển thị trong UI phải chạy được thật trên iPhone không jailbreak, hoặc
bị ẩn/ghi rõ “cần PC Bridge/SSH”**. Không giữ nút giả, lệnh giả, thông báo “thành công” giả.

Làm việc theo giai đoạn (Phase 0 → 7). Mỗi phase: tra cứu nguồn thật → code → kiểm tra tĩnh → commit
riêng → cập nhật checkpoint. Không dừng giữa chừng để hỏi “làm tiếp không”.

---

## 1. Sự thật đã xác minh (không khảo sát lại)

### 1.1 Mã nguồn (đọc trực tiếp tại `2579938`)
- `Sources/Services/TermuxShellEngine.swift` (1607 dòng): shell **giả lập bằng `switch` ~87 nhánh `case`**,
  không có `ios_system`, không có WebAssembly, không có SSH thật. `apt/apt-get/pkg` (dòng ~928, ~1310–1387)
  chỉ là vỏ bọc `pip install` cho wheel thuần Python (`py3-none-any`); mọi gói C/ELF đều thất bại.
- `Sources/Services/AuthSessionService.swift` (216 dòng): OAuth PKCE chung qua `ASWebAuthenticationSession`,
  **bắt người dùng tự nhập `clientID` + redirect `agentdeck://...`**. Không có cấu hình sẵn cho Google
  hay ChatGPT → luồng không thể hoàn tất. Đây là nguyên nhân gốc của lỗi đăng nhập.
- `Sources/Models/AgentModels.swift`: chỉ có 3 `ProviderKind`: `openAICompatible`, `geminiNative`,
  `appleFoundation`; `ProviderAuthMode`: `apiKey`, `oauthPKCE`, `remoteBridge`.
- `Sources/Services/AgentRuntime.swift` (513), `AgentStreaming.swift` (188), `AgentTurnPolicy.swift` (199),
  `ToolRegistry.swift` (1295): có khung nhưng chưa xác nhận vòng lặp function-calling thật theo từng provider.

### 1.2 IPA `v0.1.0` (đọc trực tiếp bằng `unzip -l`)
- `Python.xcframework` nhúng đúng chuẩn PEP 730: **68 extension module đã chuyển thành `.framework` + `.fwork`**,
  0 file `.so` rời; có `_ssl`, `_hashlib`, `_ctypes`, `zlib`, `pyexpat`, `_sqlite3`.
- Không có `_posixsubprocess`/`_multiprocessing` (đúng với iOS) → mọi code Python gọi `subprocess`/`os.fork`
  sẽ lỗi. Stdlib nằm ở `AgentDeck.app/python-stdlib/`, có `pip-26.2.2` + `pip.whl`.
- Dọn khỏi bundle: `_testclinic_limited`, `_testmultiphase`, `_xxtestfuzz`, `xxlimited`, `xxlimited_35`
  (module test, chỉ làm IPA nặng thêm).

### 1.3 Ràng buộc nền tảng iOS (bắt buộc thiết kế theo)
1. App không jailbreak **không thể `fork`/`exec`/`posix_spawn` binary tải về**, không thể `dlopen` Mach-O chưa ký
   nằm trong `Documents/`. ⇒ `apt` kiểu Debian chạy native là **không thể**. Phải dùng các tầng thay thế ở §3.
2. Wheel Python có extension C cài lúc runtime **không load được** (`.so` chưa ký). Chỉ wheel thuần Python
   chạy được; gói C phải được build sẵn thành framework lúc CI.
3. SideStore/AltStore/Feather **ký lại và đổi bundle ID** (thêm Team ID) ⇒ OAuth client loại “iOS” của Google
   (gắn bundle ID) không ổn định. Ưu tiên luồng **loopback `http://127.0.0.1:<port>`** hoặc **device code**.
4. Google chặn OAuth trong `WKWebView` (`disallowed_useragent`) ⇒ chỉ dùng `ASWebAuthenticationSession`
   hoặc Safari.
5. Bản unsigned: KHÔNG thêm `CODE_SIGN_ENTITLEMENTS`; không dùng capability cần entitlement trả phí.

---

## 2. Quy tắc kỹ thuật bắt buộc (giữ nguyên từ các phiên trước)

1. **Tra cứu trước, code sau**: mỗi tính năng/UI mới phải đọc mã nguồn mở iOS thật qua
   `gh api repos/<owner>/<repo>/contents/<path>` hoặc tài liệu chính thức, ghi lại repo/tag/file đã tham chiếu
   vào commit message. Không tự bịa API, endpoint, client ID.
2. **Tiếng Việt tự nhiên, nhất quán toàn app** (nhãn, lỗi, hướng dẫn). Thông báo lỗi phải nêu **nguyên nhân +
   cách khắc phục**, không in stack trace thô cho người dùng (stack trace đưa vào Chẩn đoán).
3. Swift/XcodeGen pitfalls:
   - `private let appearance = DeckAppearance()` (không bao giờ `private var`).
   - File có `import SwiftTerm` phải ghi `SwiftUI.Color`.
   - Không gọi `processSizeChange(newSize:)` (internal); dùng `setNeedsLayout()`.
   - Runestone 0.5.2: `DefaultTheme()`, tự viết struct conform `CharacterPair`.
   - Giữ `-skipPackagePluginValidation` trong `.github/workflows/build-ipa.yml`.
   - Tách `body` lớn thành `@ViewBuilder` nhỏ (type-checker Xcode 26.6).
   - Mọi file > 800 dòng (`TermuxShellEngine.swift`, `ToolRegistry.swift`) phải tách module khi sửa.
4. **Không có `TODO`, stub, nút không hoạt động**. Tính năng chưa làm được → ẩn hoặc gắn nhãn
   “Cần PC Bridge / SSH” kèm hướng dẫn.
5. **Trung thực kiểm chứng**: Linux chỉ kiểm tra được tĩnh + CI. Mọi báo cáo tách rõ
   `Verified (CI/tĩnh)` / `Chưa test trên iPhone`. Không ghi “đã chạy” khi chưa có phản hồi thiết bị.
6. Không hardcode secret của người dùng. API key/token lưu Keychain
   (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

---

## 3. Kiến trúc mục tiêu v0.2.0

```
UI (SwiftUI, HIG, tiếng Việt)
 ├─ Terminal (SwiftTerm)  ─► ShellKernel
 │                            ├─ Tầng 1: ios_system builtins (ls, cat, grep, sed, awk, tar, gzip, curl, ssh, scp, git(libgit2)…)
 │                            ├─ Tầng 2: WebAssembly commands (pkg install → .wasm, chạy bằng runtime WASI)
 │                            ├─ Tầng 3: Python 3.13 in-process (python3, pip, console_scripts thuần Python)
 │                            ├─ Tầng 4: JavaScriptCore (node-lite / js)
 │                            └─ Tầng 5: Remote Linux thật qua SSH / PC Bridge (apt, gcc, ffmpeg, docker…)
 ├─ Agent Console ─► AgentLoop (function-calling thật) ─► ToolRegistry ─► ShellKernel / FS / Web / Git
 └─ Accounts ─► AuthKit (API key | OAuth loopback | Device code | Import token từ PC)
```

Lệnh `apt install X` / `pkg install X` phải chạy **resolver theo thứ tự**:
builtin có sẵn? → gói WASM trong index? → wheel thuần Python / wheel iOS build sẵn? → nếu có SSH đang kết nối
thì đề xuất `remote apt install X` → nếu không có gì: báo rõ “Gói X là binary Linux, iPhone không chạy được;
kết nối SSH/PC Bridge để cài”. In tiến trình thật (tải bao nhiêu byte, giải nén, đăng ký lệnh).

---

## 4. Các giai đoạn thực hiện

### Phase 0 — Chẩn đoán & bắt crash (làm đầu tiên)
- Tích hợp crash reporter: tra `kstenerud/KSCrash` (MIT) hoặc `microsoft/plcrashreporter`, cộng `MetricKit`
  (`MXMetricManager`, `MXDiagnosticPayload`). Lưu báo cáo vào `Documents/Diagnostics/`, có nút
  **“Xuất nhật ký lỗi”** (Share Sheet, `.zip`).
- Bọc mọi điểm vào Python (`Py_Initialize`, `PyRun_*`) và shell bằng hàng đợi riêng + timeout + bắt lỗi;
  một lệnh hỏng không được làm sập app.
- `SelfTestRunner`: mở rộng từ 10 lên đủ cho mỗi tầng (ios_system, wasm, python+ssl, pip install thuần Python,
  Keychain, SSE streaming, OAuth loopback listener, SSH). Kết quả hiển thị ✅/❌ + lý do tiếng Việt.
- **Tiêu chí xong**: mở app → Chẩn đoán → “Chạy tự kiểm tra” → xuất được file `.zip` gửi lại.

### Phase 1 — Shell thật (thay vỏ `switch`)
- Tra cứu & tích hợp `holzschu/ios_system` (+ `holzschu/network_ios`, `holzschu/libssh2-for-iOS`) theo đúng cách
  `holzschu/a-shell` nhúng xcframework. Ghi rõ license từng framework vào `THIRD_PARTY_NOTICES.md`.
- Tách `TermuxShellEngine.swift` thành: `ShellKernel` (parser: pipe `|`, `>`, `>>`, `<`, `&&`, `||`, `;`, biến
  môi trường, glob, quote), `BuiltinCommands`, `CommandRouter`, `JobControl` (Ctrl-C hủy thật bằng
  `ios_kill`/cancellation).
- `stdin/stdout/stderr` nối với `SwiftTerm` qua PTY giả (`ios_system` hỗ trợ `thread_stdout`); hỗ trợ lệnh
  tương tác (`python3` REPL, `ssh`, `nano`/`vim` bản ios_system).
- Gõ tiếng Việt Telex/VNI trong SwiftTerm: xử lý `markedText`/`setMarkedText` (UITextInput) — chỉ gửi ký tự
  khi IME commit; tham chiếu cách SwiftTerm `iOSTextInput` xử lý.
- **Tiêu chí xong**: `ls -la | grep py > out.txt && cat out.txt`, `curl -I https://example.com`,
  `tar czf a.tgz dir`, `git clone https://github.com/<repo>` chạy được (tĩnh + CI).

### Phase 2 — Trình quản lý gói thật (`pkg`/`apt`)
- Tầng WASM: tra cứu `holzschu/a-shell-commands` (cách a-Shell phân phối `.wasm`), chọn runtime WASI chạy được
  trên iOS không JIT (vd `bytecodealliance/wasm-micro-runtime` chế độ interpreter, hoặc WebKit WASM trong
  `JSContext`/`WKWebView`). Index gói dạng JSON trên GitHub Release của repo này, có SHA-256.
- Tầng Python: `pip install` cài vào `Documents/python/site-packages`, tự sinh shim `console_scripts`, kiểm tra
  tag wheel trước khi cài; gói có C extension → thông báo rõ. Cung cấp sẵn trong CI các gói C phổ biến build
  thành framework theo PEP 730 (tham chiếu `beeware/mobile-forge`, `pypa/cibuildwheel` iOS): `numpy`,
  `cryptography`, `pydantic-core`, `lxml`, `pillow` (chọn theo kích thước IPA).
- SSL cho script người dùng: đặt `SSL_CERT_FILE` = `certifi` bundle hoặc dùng `truststore`.
- Lệnh: `pkg search|install|remove|list|upgrade|info`; `apt`/`apt-get` là alias chạy resolver §3.
- **Tiêu chí xong**: `pkg install cowsay` (python), `pkg install <1 gói wasm>`, `pip install requests rich`,
  `python3 -c "import requests;print(requests.get('https://httpbin.org/get').status_code)"` → 200.

### Phase 3 — Remote Linux thật (để có `apt` thật)
- SSH client native: tra `orlandos-nl/Citadel` (SwiftNIO SSH) hoặc libssh2 từ ios_system. Quản lý host, key
  ed25519 sinh trong app (Keychain), known_hosts, nối thẳng vào SwiftTerm.
- `remote <lệnh>` và chế độ “Phiên Linux” toàn màn hình; PC Bridge hiện có giữ làm phương án thứ hai.
- **Tiêu chí xong**: kết nối VPS/PC → `sudo apt install htop && htop` hiển thị đúng trong SwiftTerm.

### Phase 4 — Đăng nhập & tài khoản (sửa tận gốc)
Thiết kế lại `AuthSessionService` thành `AuthKit` với các phương thức, mỗi provider có **cấu hình dựng sẵn**,
người dùng không phải nhập client ID:

| Provider | Phương thức 1 (chính thức, ổn định) | Phương thức 2 (đăng nhập tài khoản) |
|---|---|---|
| OpenAI / ChatGPT | API key `platform.openai.com` | “Đăng nhập bằng ChatGPT”: tái hiện luồng của `openai/codex` (`codex-rs/login`): PKCE + loopback listener `127.0.0.1:1455` bằng `Network.NWListener` trong app + `ASWebAuthenticationSession`; hoặc device-code nếu repo codex có. Refresh token tự động. |
| Google Gemini | API key Google AI Studio | “Đăng nhập bằng Google”: tái hiện luồng `google-gemini/gemini-cli` (`packages/core/src/code_assist/oauth2.ts`): OAuth installed-app + loopback, gọi Code Assist API. |
| Anthropic Claude | API key `console.anthropic.com` | Import token từ PC (Phase 4c) |
| OpenRouter, Groq, DeepSeek, xAI, Mistral | API key | — |
| Ollama / LM Studio (LAN) | URL + tùy chọn key | Tự dò mDNS `_ollama._tcp` nếu có |
| Apple On-Device | `FoundationModels` (iOS 26+) | — |

- **Bắt buộc** đọc client ID, endpoint authorize/token, scope, redirect, header từ mã nguồn hiện tại của
  `openai/codex` và `google-gemini/gemini-cli` bằng `gh api` (thông tin trong prompt này là *recalled*, phải xác
  minh lại). Ghi tag/commit nguồn vào code comment.
- 4c — **Import từ PC**: quét QR / mở file `~/.codex/auth.json`, `~/.gemini/oauth_creds.json` để dùng phiên đã
  đăng nhập trên máy tính.
- UI tài khoản (tham chiếu Settings của `khcrysalis/Feather`, `AugustDev/enchanted`): danh sách provider →
  trạng thái (Đã đăng nhập / Hết hạn / Chưa cấu hình) → nút “Đăng nhập”, “Kiểm tra kết nối” (gọi `/models`),
  “Đăng xuất”. Lỗi phải nói rõ: sai key, hết hạn, chặn vùng, hết quota, mạng.
- **Tiêu chí xong**: mỗi phương thức có test tĩnh cho URL dựng ra + test listener loopback trong
  `SelfTestRunner`; nhập API key OpenAI/Gemini → “Kiểm tra kết nối” trả danh sách model.

### Phase 5 — Agent thật (function-calling + vòng lặp tool)
- Tra cứu kiến trúc: `openai/codex` (codex-rs: agent loop, approval, sandbox policy), `google-gemini/gemini-cli`
  (tool scheduler), `sst/opencode`, `MacPaw/OpenAI` (Swift SSE), `jamesrochabrun/SwiftAnthropic`.
- Adapter theo provider: OpenAI Responses API (`tools`, `function_call`), Chat Completions (tương thích),
  Anthropic Messages (`tool_use`/`tool_result`), Gemini (`functionDeclarations`/`functionCall`). Streaming SSE
  bằng `URLSession.bytes`, hủy được.
- Tools tối thiểu: `shell` (qua ShellKernel), `read_file`, `write_file`, `apply_patch` (unified diff, hiển thị
  diff trước khi áp), `list_dir`, `search_files`, `python_exec`, `web_search`, `web_fetch`, `git_*`.
- Chế độ phê duyệt: Hỏi mỗi lần / Tự động trong workspace / Toàn quyền; giới hạn số bước, timeout mỗi tool,
  nén ngữ cảnh khi gần giới hạn token, lưu phiên chat (SwiftData/SQLite) và tiếp tục được.
- UI: hiển thị từng bước tool (đang chạy / xong / lỗi), output thu gọn, nút Dừng.
- **Tiêu chí xong**: prompt “tạo `hello.py` in Xin chào, chạy nó và cho tôi kết quả” → agent gọi
  `write_file` → `python_exec` → trả kết quả, với cả OpenAI và Gemini (test bằng mock server trong unit test).

### Phase 6 — Editor & UI
- Runestone + Tree-sitter: tra `simonbs/Runestone` docs + `simonbs/TreeSitterLanguages`; thêm Python, Swift,
  JS/TS, JSON, Markdown, Bash, C/C++, HTML/CSS; theme sáng/tối theo hệ thống.
- Rà toàn bộ màn hình: ẩn mọi tính năng chưa chạy được; mọi nhãn tiếng Việt; Dynamic Type; VoiceOver cơ bản.
- Onboarding 3 bước lần đầu: chọn provider → đăng nhập/nhập key → chạy tự kiểm tra.

### Phase 7 — Kiểm tra, phát hành, bàn giao
- Unit test (XCTest) cho: parser shell, resolver gói, dựng URL OAuth/PKCE, adapter tool-calling (mock),
  Keychain. Thêm bước `xcodebuild test` (simulator) vào CI.
- Cập nhật `scripts/verify_static.py`: chặn `TODO`/`FIXME`, chặn `private var appearance`, chặn
  `CODE_SIGN_ENTITLEMENTS`, chặn module test Python trong bundle, chặn chuỗi UI tiếng Anh còn sót (danh sách trắng).
- Phát hành `v0.2.0` qua CI, cập nhật `source.json`, `README.md`, `CHANGELOG.md`, checkpoint.

---

## 5. Lệnh kiểm tra & phát hành

```bash
cd "/home/phuc/Bản tải về/ipa_crack/AgentDeck-iOS"
PYTHONDONTWRITEBYTECODE=1 python3 scripts/verify_static.py
python3 -c 'import yaml; yaml.safe_load(open("project.yml")); yaml.safe_load(open(".github/workflows/build-ipa.yml"))'
bash -n scripts/*.sh
! grep -rn "private var appearance" Sources/
! grep -rnE "TODO|FIXME" Sources/
git push origin main            # CI build iphoneos + iphonesimulator
gh run watch --repo lorizenn-2710/AgentDeck-iOS
gh workflow run build-ipa.yml --repo lorizenn-2710/AgentDeck-iOS -f release_version=0.2.0 -f publish_release=true
gh release download v0.2.0 --repo lorizenn-2710/AgentDeck-iOS -D build/release-v0.2.0 && sha256sum build/release-v0.2.0/*.ipa
```
Mỗi phase là 1 commit (hoặc nhiều commit nhỏ) có CI xanh; không gộp tất cả vào một commit khổng lồ.

---

## 6. Định dạng báo cáo cuối mỗi phase

```
PHASE <n>: <tên>
Files: <danh sách file đổi/thêm>
Nguồn tham chiếu: <owner/repo@tag:path>
Verified: <verify_static / CI run id / test>
Chưa test trên iPhone: <liệt kê>
Rủi ro: <1 dòng>
Tiếp theo: <phase/lệnh>
```

---

## 7. Rủi ro đã biết (ghi rõ trong UI và README)
- “Đăng nhập bằng ChatGPT/Google” dùng luồng của CLI chính thức (client ID công khai trong mã nguồn mở); nhà cung
  cấp có thể đổi/chặn bất cứ lúc nào → luôn giữ API key làm phương án chính.
- `ios_system` + WASM không thay thế được Linux đầy đủ; gói native Linux chỉ chạy qua SSH/PC Bridge.
- Kích thước IPA tăng (ios_system + gói Python C): theo dõi, mục tiêu < 120 MB.
- Mọi phần chưa có phản hồi từ iPhone thật phải giữ nhãn “chưa kiểm chứng trên thiết bị”.
