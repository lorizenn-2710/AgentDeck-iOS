# Thiết kế HybridShell (native + giả lập) — v0.3.0

Tài liệu này là kết quả L0: đọc mã nguồn thật của bốn dự án rồi chốt cách AgentDeck-iOS chạy
“chạy thật được thì chạy thật, không được thì giả lập”. Mọi API dưới đây đều có đường dẫn tới file
đã đọc; không có endpoint hay API tự đặt.

## 0. Nguồn đã đọc và commit neo

| Dự án | Commit | Giấy phép | Dùng cho |
|---|---|---|---|
| `holzschu/ios_system` | `922d0912973891724ce32e0026a6ba1e45de33d2` | BSD-3-Clause | Tầng native trong tiến trình |
| `holzschu/a-shell` | `b28865e338cbfcc2cf22c57bdca8f7578fd8c08a` | BSD-3-Clause (phần lớn) | Cách đóng gói lệnh/framework |
| `ish-app/ish` | `35bf43d137364ebbbc155be7d1d7aa980b49333d` | GPLv3 (+ điều khoản iOS) | Engine giả lập i386 user-mode |
| `utmapp/UTM` | `3d4b8d8cb1ce93a8b1a9610695c12487685f0c15` | Apache-2.0 | QEMU/TCI cho Debian arm64 |

Số đo và bằng chứng chạy thật nằm ở `docs/BENCH-LINUX.md`.

## 1. Vì sao phải lai

iOS không jailbreak:

- không `fork`/`exec`/`posix_spawn` binary tải về;
- không JIT (trừ khi người dùng bật bằng StikDebug);
- không `dlopen` Mach-O chưa ký trong `Documents/`.

⇒ Chỉ mã **đã ký cùng IPA** mới chạy native. Mọi thứ cài sau (`apt install`, `.apk`, `.deb`) phải chạy
trong một máy ảo/giả lập nằm trong tiến trình app. `ios_system` cung cấp tầng native; iSH cung cấp
Linux i386 user-mode; QEMU/TCI là phương án Debian arm64.

## 2. Kiến trúc

```text
SwiftTerm / Agent tool `shell`
        │  (một parser chung: pipe, redirect, &&, ||, ;, quote, glob, heredoc, biến)
        ▼
HybridShell ── CommandRouter ── route.json (~/.agentdeck/route.json)
        │
        ├─ 1. ShellBuiltin      cd/export/alias/history/jobs/which…      native (Swift)
        ├─ 2. NativeCatalog     ios_system + framework nhúng trong IPA    native (ios_system)
        ├─ 3. NativeRuntime     python3/pip (CPython 3.13), js (JSC)      native (in-process)
        ├─ 4. LinuxEngine       iSH (Alpine/Debian i386)                   giả lập (iSH)
        ├─ 5. RemoteEngine      SSH/PC Bridge (tùy chọn)                   remote
        └─ 6. Không có          gợi ý `apt install <gói>`                  —
```

### 2.1. Hợp đồng engine

`Sources/Services/Hybrid/LinuxEngine.swift`:

```swift
protocol LinuxEngine: AnyObject {
    var id: String { get }
    var kind: EngineKind { get }          // native / emulated / remote
    func boot() async throws
    func shutdown() async
    func run(_ command: String, stdin: Data?, cwd: String,
             environment: [String: String]) async throws -> EngineResult
    func openInteractivePTY(cols: Int, rows: Int) async throws -> PTYSession
    func pathContains(_ executable: String) async -> Bool   // quét PATH guest, có cache
    func install(packages: [String], using manager: PackageManager) async throws -> EngineResult
    func snapshot() async throws -> URL
    func restore(from: URL) async throws
}
```

`EngineResult` giữ `stdout: Data`, `stderr: Data`, `status: Int32`, `duration`.

### 2.2. Thứ tự chọn engine

1. Nếu người dùng gõ tiền tố `native`, `emu`, `remote` → ép engine đó, không fallback.
2. Builtin shell → native.
3. `route.json` có ghi đè cho lệnh → dùng engine đã ghi.
4. `NativeCatalog` có lệnh → native.
5. Runtime native (python3/pip/node) → native; nếu thiếu module/extension C → chuyển cả lệnh sang guest
   (một dòng mờ `[→ giả lập]`).
6. Guest đang chạy và `which <lệnh>` trong guest thấy → giả lập.
7. Remote đang bật + người dùng chọn “ưu tiên máy từ xa” → remote.
8. Không có → lỗi kèm gợi ý cài (`apt install`, tra `apk search` trong guest).

`which -a` in tất cả nơi có lệnh, mỗi dòng một nhãn `[native]`, `[giả lập]`, `[remote]`.

### 2.3. Pipe chéo engine

- Pipeline được chạy từng stage; `stdout` của stage trước là `stdin` của stage sau. Terminal hiện nối
  pipeline dạng UTF-8 (đủ cho text tools); dữ liệu nhị phân nên dùng file + redirect, không đi qua pipe
  chuỗi. Engine trả `Data` để giai đoạn sau chuyển sang pipe nhị phân mà không đổi API.
- Stage native chạy đồng bộ trong tiến trình; stage giả lập gọi `IshEngine.run(...)` và nhận `stdin`
  qua pipe tạm trong guest (`/tmp/.agentdeck-stdin-<uuid>`), ghi `stdout`/`stderr` ra file tạm rồi đọc
  lại qua fakefs (host đọc trực tiếp thư mục `data/`).
- Kích thước buffer mặc định 8 MiB cho pipe trong RAM; vượt ngưỡng thì chuyển sang file tạm để không
  làm app bị jetsam. `set -o pipefail` lấy mã lỗi lớn nhất khác 0; `$?` là mã của stage cuối.
- Lệnh tương tác (`vim`, `htop`, REPL, `ssh`) không đi qua pipeline buffer mà mở PTY của đúng engine,
  nối trực tiếp SwiftTerm; `Ctrl-C` gửi `SIGINT` vào đúng PTY/tiến trình con, không kill cả app.

### 2.4. Ánh xạ đường dẫn

| Trong app | Native | Guest (iSH) |
|---|---|---|
| `Documents/Workspace` | `/Workspace` (shell ảo) | `/workspace` (mount `realfs`) |
| `Documents/home` | `~` | `/root` (bind cùng nội dung) |
| `Documents/Linux/<env>/root` | — | `/` (fakefs gốc) |
| `Documents/Linux/<env>/root/data` | — | host path chứa dữ liệu fakefs |
| `~/.agentdeck/route.json` | `Documents/home/.agentdeck/route.json` | `/root/.agentdeck/route.json` |

Guest mount workspace bằng `do_mount(&realfs, <host path>, "/workspace", "", 0)`; đường dẫn host nằm
trong container app nên iOS cho phép. Không dùng security-scoped bookmark cho `/workspace` vì đây là
thư mục của chính app, không phải thư mục người dùng chọn ngoài container.

### 2.5. Khởi động iSH trong tiến trình

Các API đã đọc trong `ish-app/ish@35bf43d`:

| Việc | API / file |
|---|---|
| mount root fakefs | `mount_root(&fakefs, "<root>/data")` — `kernel/init.c`, `app/AppDelegate.m:78` |
| tạo init task | `become_first_process()` — `kernel/init.c:87` |
| tạo session mới | `become_new_init_child()` — `kernel/init.c:101`, `app/TerminalViewController.m:157` |
| tạo PTY | `pty_open_fake(&driver)` — `fs/pty.c:153` |
| nối stdio | `create_stdio("/dev/pts/N", TTY_PSEUDO_SLAVE_MAJOR, N)` — `kernel/init.c:146` |
| chạy lệnh | `do_execve(path, argc, argv, envp)` + `task_start(current)` — `kernel/exec.c:639`, `kernel/task.c:123` |
| nhận output | `tty_driver_ops.write` — `app/Terminal.m:355` |
| nhận input | `tty_input(tty, bytes, len, 0)` — `app/Terminal.m:220` |
| resize | `tty_set_winsize(tty, {.col, .row})` — `app/Terminal.m:170` |
| biết lệnh kết thúc | `exit_hook` — `app/AppDelegate.m:44` |
| mount workspace | `do_mount(&realfs, host, "/workspace", "", 0)` — `kernel/fs.h` |
| import rootfs | `fakefs_import(tar.gz, dir)` — `tools/fakefs.c:80`, `app/Roots.m:137` |

Ta **không** nhúng cả app iSH (UIKit/hterm/WKWebView). Chỉ nhúng `libish.a`, `libish_emu.a`,
`libfakefs.a` và viết `Sources/Bridge/IshBridge.c` tối giản: boot một lần, mỗi session một PTY + task,
output đẩy vào ring buffer cho Swift đọc. Rootfs được CI `fakefsify` sẵn rồi đóng gói nguyên thư mục
(`data/` + `meta.db`), nên app chỉ cần giải nén, **không cần libarchive** lúc chạy.

### 2.6. Tầng native: ios_system

`ios_system/ios_system.h` cung cấp:

- `ios_system(const char*)`, `ios_executable`, `ios_popen`, `ios_kill`/`ios_interruptpid`;
- `thread_stdin/thread_stdout/thread_stderr` là `FILE*` theo thread;
- `commandsAsArray()`, `getoptString`, `operatesOn` để autocomplete;
- `ios_setMiniRoot`/`ios_setAllowedPaths` để giới hạn trong `Documents`;
- `replaceCommand`/`addCommandList` để đăng ký thêm lệnh.

Cách chạy một lệnh native không tương tác trong `NativeShellEngine`:

1. `ios_setMiniRoot(documentsPath)`, `initializeEnvironment()`, đặt `PATH`, `HOME`, `SSL_CERT_FILE`.
2. Tạo `tmpfile()` cho stdout/stderr (và stdin nếu có), gán `thread_stdout`/`thread_stderr`/
   `thread_stdin` trong cùng thread.
3. Gọi `ios_system(command)`; đọc lại file; trả `Data`.
4. Lệnh tương tác dùng `ios_setStreams`/PTY và chạy trên thread riêng, `ios_kill` khi Ctrl-C.

Framework nhúng (release `v3.0.6`, checksum lấy từ GitHub API):

| Framework | SHA-256 |
|---|---|
| ios_system | `c9c6dc4cde45cc271ccc8bd0553ce4d3149eced1f0ee3d9e0ce01885d93526e6` |
| files (ls/cp/mv/rm/mkdir…) | `5db63958f686cc79f107bafd0d50feff32fb2b64d0dd976478c5dd405f7600b0` |
| shell (sh, ln, touch…) | `89da3b8bd7f83e42a2311aeac54c38acc7a2f9c2fc0d0d27f75897b393cdfec2` |
| tar | `74146ae19720d3d885d181bce4be2b6b92f11d306a47aa07486bf0dd35fc8f68` |
| text (grep/sed/awk…) | `9eef16c23ddaa03d5f28ce2183737b1dbdcfb06e6dc46035a404d9e0f3828604` |
| awk | `675d3b2e3b5ba60ae1a727528b2cf5e11eda262d404c1e9708dc7e061898df86` |
| curl_ios | `f9a74e005115aad3b51dd8daa2fb4727eb8425018805d7dd2973e598af65f968` |
| libssh2 (curl phụ thuộc) | `cacfe1789b197b727119f7e32f561eaf9acc27bf38cd19975b74fce107f868a6` |
| openssl (curl/libssh2 phụ thuộc) | `329e8317cf9bee8e138da5d032330a7a1bd2473cf44c9c083cb2f0636abb8b80` |

Ghi chú: `Package.swift` của ios_system trỏ tới tag `v3.0.7` nhưng release đó không còn asset; các
checksum trùng với `v3.0.6` nên ta pin `v3.0.6`. `scripts/fetch_ios_system.sh` kiểm SHA-256 trước khi
giải nén.

a-shell xác nhận cách làm này: `xcfs/Package.swift` dùng `binaryTarget` trỏ release có checksum;
`ci/native-frameworks.sh` tải mã nguồn ios_system theo commit + checksum rồi build `ios_system.framework`
cho từng SDK. Ta dùng bản release để CI nhanh, nhưng giữ đường build-from-source trong
`Vendor/README.md` nếu cần vá.

### 2.7. iSH build

- Linux CLI: `meson setup build -Dkernel=ish -Dengine=asbestos && ninja -C build`; chạy
  `./ish -f <fakefs> /bin/sh` (README iSH). Cần clang+lld cho VDSO; trên Linux có thể dùng
  `gcc -m32` nếu không có clang (đã thử, xem BENCH).
- iOS: cross file tương tự `app/xcode-meson.sh` (clang từ `xcrun`, `-arch arm64`, host_machine darwin
  aarch64), build `libish.a`, `libish_emu.a`, `libfakefs.a`. Không bật JIT, không entitlement.
- iSH dùng `asbestos/gadgets-aarch64` cho host arm64; không cần sinh mã lúc chạy.

### 2.8. Debian arm64 (QEMU)

UTM chứng minh cách làm: `scripts/build_dependencies.sh:1054` bật
`--enable-tcg-threaded-interpreter` cho build TCI, `Services/UTMJailbreak.m:74,97` đọc
`CS_DEBUGGED` bằng `csops` để biết có JIT, `Platform/Main.swift:58` chọn JIT/TCI. AgentDeck chỉ nhúng
`qemu-system-aarch64` + virtio (blk/net slirp/serial/9p) và một image nocloud; nếu không có JIT thì
chạy TCI và gắn nhãn “Chế độ chậm”. Đây là L3b, không chặn L1/L2.

## 3. Gói và apt

- Terminal chính: `apt`/`apt-get` là shim Swift → gọi guest `apk` với bảng đổi tên:
  `build-essential→build-base`, `python3-pip→py3-pip`, `openssh-client→openssh-client`,
  `vim→vim`, `git→git`, `curl→curl`, `wget→wget`, `htop→htop`, `file→file`, `less→less`, `jq→jq`,
  `nano→nano`, `tmux→tmux`, `gcc→gcc`, `make→make`, `sqlite3→sqlite`, `zsh→zsh`, `bash→bash`.
- `apt update/upgrade/install/remove/search/list/show` in nguyên lệnh `apk` thật đang chạy.
- Sau mỗi lần cài/xóa: xóa cache `which` của guest, quét lại PATH, cập nhật `route.json` (không lưu
  đường dẫn tuyệt đối, chỉ lưu lệnh + engine).
- Gói không có trong Alpine: báo rõ “không có trong kho Alpine i386”, gợi ý tên gần đúng từ
  `apk search`, không giả vờ cài thành công.

## 4. Giao diện (L5)

- Màn “Môi trường Linux” (`LinuxEnvironmentsView`), Form `.insetGrouped`, tiếng Việt:
  danh sách môi trường (tên, engine, dung lượng, Đang chạy/Đã dừng), nút Tạo môi trường.
- Tạo: Alpine nhẹ / Alpine Dev / Debian i386 (thử nghiệm) / Debian ARM64. Tải bằng
  `URLSession` background + `URLSessionDownloadDelegate`, hiện MB/s, thời gian còn lại, kiểm SHA-256,
  kiểm dung lượng trống bằng `volumeAvailableCapacityForImportantUsage`.
- Mỗi môi trường: Mở terminal, Dừng, Khởi động lại, Snapshot/Khôi phục, Xuất/Nhập `.tar.gz`
  (iOS không có zstd sẵn; gzip có trong libz và đã kiểm tra round-trip. Nếu cần `.tar.zst`, thêm libzstd
  vào IPA ở giai đoạn sau.)
  Đổi tên, Đặt mặc định, Xóa; hiện CPU/RAM/dung lượng.
- “Định tuyến lệnh”: xem/sửa engine ưu tiên từng lệnh, xem lệnh đang có ở đâu.

## 5. Giới hạn đã biết (ghi trong app)

- Trên CI Linux chỉ chứng minh được iSH CLI + image, **không** chứng minh chạy trên iPhone.
- iOS có thể kill app khi chạy iSH lâu; cần lưu fakefs định kỳ và tự kiểm tra `meta.db` khi mở lại.
- Không có JIT: iSH là interpreter; tốc độ thấp hơn native nhưng không cần StikDebug.
- QEMU TCI rất chậm; chỉ dùng khi thật cần Debian arm64.
- GPLv3 của iSH: bản sideload cá nhân, không phát hành App Store; `THIRD_PARTY_NOTICES.md` ghi rõ.
