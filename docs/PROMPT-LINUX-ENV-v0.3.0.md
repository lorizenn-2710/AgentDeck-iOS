# PROMPT 3 — MÔI TRƯỜNG LINUX RIÊNG, CHẠY LAI NATIVE + GIẢ LẬP (AgentDeck Linux) → v0.3.0
(Chạy SAU `docs/PROMPT-UPDATE-v0.2.0.md`, TRƯỚC `docs/PROMPT-HARDENING-v0.4.0.md`.)

## 0. Vai trò & mục tiêu
Bạn là kỹ sư hệ thống/iOS chính của AgentDeck-iOS (`/home/phuc/Bản tải về/ipa_crack/AgentDeck-iOS`,
repo `lorizenn-2710/AgentDeck-iOS`). App chỉ dành cho một người dùng cá nhân, cài bằng sideload; **không cần xử lý
bản quyền/phân phối**, được tự do nhúng iSH, QEMU, ios_system… vào cùng một IPA.

Mục tiêu: một terminal duy nhất, chạy theo nguyên tắc **“chạy thật được thì chạy thật, không được thì giả lập”**:
- Lệnh có bản biên dịch native iOS trong app → chạy native (nhanh như app thường).
- Lệnh không có bản native (gói `apt`/`apk` Linux) → tự chạy trong môi trường Linux giả lập trên máy.
- Người dùng gõ `apt update`, `apt upgrade`, `apt install <gói>` rồi gõ thẳng tên công cụ là chạy, không cần biết
  nó đang chạy native hay giả lập. Không cần mạng sau khi tải, không cần SSH (SSH chỉ là tùy chọn tăng tốc).

## 1. Sự thật đã xác minh (2026-12-11)
- iPhone không jailbreak cấm `exec` file tải về, cấm JIT, cấm `dlopen` Mach-O chưa ký, không có host `fork` dùng
  được ⇒ “chạy thật” chỉ áp dụng cho mã **đã biên dịch sẵn và nằm trong IPA** (được ký cùng app khi sideload).
  Mọi thứ tải về sau ⇒ phải giả lập. Dung lượng không phải giới hạn.
- `holzschu/ios_system` (BSD-3): chạy lệnh Unix biên dịch thành framework ngay trong tiến trình app (cách
  `holzschu/a-shell` làm) ⇒ tầng native.
- `ish-app/ish`: giả lập **i386 user-mode** + dịch syscall, tự giả lập `fork` trong tiến trình; interpreter
  “gadget” threaded-code nhanh hơn switch 3–5x; rootfs Alpine i386 qua `tools/fakefsify`; build được CLI trên
  Linux/macOS (`./ish -f alpine /bin/sh`) ⇒ test image trên CI Linux. Thư mục `emu/ asbestos/ kernel/ fs/ linux/
  app/ tools/`.
- `utmapp/UTM`: QEMU cho iOS; không JIT ⇒ TCI, Debian rất chậm (theo tìm web, chưa đo).
- `jart/blink`: dùng host `fork` ⇒ không dùng được trên iOS (recalled, kiểm lại nếu định dùng).
- `StephenDev0/StikDebug`: bật JIT cho app sideload (người dùng tự cài, không nhúng).
- CPython 3.13 native đã có trong IPA (68 extension module dạng framework, có `_ssl`, `_ctypes`, `_sqlite3`).

## 2. Kiến trúc lai
```
Terminal (SwiftTerm) / Agent tool `shell`
        │
   HybridShell (parser chung: pipe, redirect, &&, ||, ;, biến môi trường, glob)
        │
   CommandRouter — với mỗi lệnh trong pipeline, chọn nơi chạy theo thứ tự:
     1. Builtin shell (cd, export, alias, history, jobs…)            → native
     2. Native catalog (ios_system + tool biên dịch sẵn trong IPA)   → native
     3. Runtime native: python3/pip (CPython), node/js (JavaScriptCore) → native
        └─ nếu gói Python cần C extension không có bản native → tự chuyển sang python3 trong giả lập
     4. Lệnh đã cài trong môi trường Linux (apk/apt, /usr/bin…)      → giả lập (iSH; Debian VM nếu chọn)
     5. Có SSH đang bật và người dùng chọn “ưu tiên máy từ xa”       → remote
     6. Không tìm thấy → gợi ý `apt install <gói>` (tra index gói)
        │
   FS chung: /workspace, ~ (=Documents/home) ánh xạ giống nhau ở native và giả lập
   Pipe chéo: native | giả lập | native nối bằng fd/pipe thật giữa các engine
```
- Lệnh ép nơi chạy: `native <lệnh>`, `emu <lệnh>`, `remote <lệnh>`; `which -a <lệnh>` in mọi nơi có lệnh kèm nhãn
  `[native]`, `[giả lập]`, `[remote]`; cấu hình ưu tiên theo từng lệnh trong `~/.agentdeck/route.json`.
- `apt`/`apt-get` trong terminal chính luôn thao tác trên môi trường giả lập mặc định; sau khi cài, router tự thấy
  lệnh mới (quét `PATH` của guest, cache, cập nhật khi `apt`/`apk` chạy xong).
- Nếu cùng một lệnh có cả native và giả lập (vd `git`, `curl`, `python3`) → mặc định native; tự rơi xuống giả lập
  khi native thiếu tính năng (vd thiếu cờ/thiếu module), ghi một dòng thông báo mờ `[→ giả lập]`.

## 3. Giai đoạn

### L0 — Nghiên cứu (trước khi code, không có phần bản quyền)
- Đọc bằng `gh api`: `holzschu/ios_system` + `holzschu/a-shell` (cách đóng gói lệnh thành framework, `ios_system()`,
  `thread_stdin/stdout`, danh sách lệnh, cách thêm lệnh mới), `ish-app/ish` (`app/` nhúng iOS, `fs/fake*.c`,
  `kernel/fork.c`, `tools/fakefsify.c`, `meson_options.txt`, API khởi động/PTY), `utmapp/UTM`
  (`Scripts/build_dependencies.sh`, build QEMU iOS, phát hiện JIT/TCI).
- Viết `docs/HYBRID-DESIGN.md`: sơ đồ router, cách nối pipe giữa ios_system và iSH (fd thật + thread bơm dữ liệu),
  ánh xạ đường dẫn, biến môi trường, tín hiệu (Ctrl-C tới đúng engine), mã thoát.
- Ghi commit/tag chính xác mọi mã bên thứ ba vào `Vendor/README.md` để build lặp lại được.

### L1 — Tầng native mở rộng
- Native catalog tối thiểu (biên dịch sẵn cho iOS arm64, nhúng IPA): coreutils/`ls cat cp mv rm mkdir grep sed awk
  find xargs sort uniq wc head tail tr cut diff`, `tar gzip bzip2 xz zip unzip zstd`, `curl wget`, `ssh scp sftp`,
  `git` (bản ios_system), `jq`, `sqlite3`, `vim`/`nano`, `less`, `lua`, `bc`, `file`, `openssl`. Tool nào a-Shell đã có
  bản iOS thì dùng lại; tool chưa có thì build trong CI theo cách ios_system (đổi `main` → entry, bỏ `fork/exec`).
- Python native: `pip install` thuần Python chạy native; gói có C extension → router đề xuất/tự cài bản trong giả
  lập (`apk add py3-<gói>` hoặc `pip` trong guest) và chạy script đó trong giả lập.
- Đo thời gian khởi chạy mỗi lệnh native, ghi `docs/BENCH-LINUX.md`.

### L2 — Engine giả lập nhẹ (iSH core) + image Alpine
- Vendor iSH core (submodule/fork cố định commit), build lib cho `iphoneos` + `iphonesimulator` trong CI. Giữ
  `-skipPackagePluginValidation`, không thêm entitlement.
- `IshEngine: LinuxEngine` (`create / boot / stop / openPTY / exec / snapshot / export / delete / stats`) chạy thread
  riêng; PTY nối SwiftTerm (resize `TIOCSWINSZ`, Ctrl-C→SIGINT, Ctrl-Z, Ctrl-D); nhiều phiên.
- Image CI tự build, đặt làm asset Release + `environments.json` (tên, phiên bản, kích thước, SHA-256, URL, engine):
  `alpine-i386-base` (minirootfs + bash, coreutils) và `alpine-i386-dev` (+ git python3 py3-pip build-base curl
  wget vim nano tmux openssh-client file less htop).
- Trong Alpine: shim `apt` → `apk` (`update`, `upgrade`, `install`→`apk add` + bảng đổi tên gói Debian→Alpine,
  `remove`, `search`, `list --installed`, `show`), in rõ lệnh `apk` thật đang chạy.
- Test CI Linux bằng iSH CLI: `apt update && apt install -y jq && jq --version`, `gcc hello.c -o h && ./h`,
  `python3 -c 'import sqlite3'`, `git clone --depth 1 <repo nhỏ>`; ghi thời gian vào `BENCH-LINUX.md`.

### L3 — Debian thật
- 3a. Debian i386 trên iSH (thử nghiệm): `debootstrap --arch=i386 --variant=minbase` (kiểm lại Debian hiện hành còn
  gói i386 userland) → `fakefsify` → `.tar.zst`. Test CI: `apt-get update`, `apt-get -y upgrade`,
  `apt-get install -y cowsay git python3`. Không ổn định → không phát hành, ghi lý do; Alpine + shim là mặc định.
- 3b. Debian arm64 trên QEMU aarch64 (cùng IPA): build QEMU iOS theo script UTM (bật TCI), chỉ
  `qemu-system-aarch64` + virtio (blk, net slirp, serial, 9p/virtiofs cho /workspace). Image nocloud qcow2 thu nhỏ,
  tự đăng nhập serial; ổ ảo mặc định 4 GB, mở rộng được; RAM VM 512 MB / 1 GB / 2 GB. Phát hiện JIT (`csops`
  `CS_DEBUGGED`) → TCG JIT, không thì TCI + nhãn “Chế độ chậm” + hướng dẫn bật JIT bằng StikDebug.
  Test CI Linux: boot + `apt-get update && apt-get install -y htop` qua serial, đo TCI vs TCG.
- Router coi Debian VM là một engine giả lập khác: người dùng chọn môi trường mặc định cho `apt`.

### L4 — Bộ định tuyến lai (trọng tâm)
- Cài `HybridShell` + `CommandRouter` theo §2; thay hẳn shell `switch` cũ.
- Pipe chéo engine: `ls | emu awk '{print $1}' | sort` phải đúng; mã thoát `$?` và `set -o pipefail` đúng.
- Lệnh tương tác (vim, htop, python REPL, ssh) chạy toàn màn hình đúng engine; Ctrl-C chỉ dừng lệnh đang chạy.
- Biến môi trường và thư mục hiện tại đồng bộ khi chuyển engine.
- `apt install X` xong → `X` gõ được ngay trong terminal chính. `apt remove X` → router bỏ lệnh.
- Agent tool `shell` dùng cùng router; tham số tùy chọn `engine` (`auto|native|emu|remote`).
- Test tự động (CI, simulator + iSH CLI): bảng 40+ lệnh mẫu, mỗi lệnh khẳng định engine được chọn và output đúng.

### L5 — Trình quản lý môi trường (UI tiếng Việt)
- Tham chiếu `utmapp/UTM` (danh sách VM), `ish-app/ish` (cài rootfs), `khcrysalis/Feather` (Form `.insetGrouped`).
- Màn “Môi trường Linux”: danh sách (tên, engine, dung lượng, Đang chạy/Đã dừng) → “Tạo môi trường”: Alpine nhẹ /
  Alpine Dev / Debian i386 thử nghiệm / Debian ARM64 đầy đủ.
- Tải bằng `URLSession` background, tiếp tục khi gián đoạn, MB/s + thời gian còn lại, kiểm SHA-256, giải nén có tiến
  trình, kiểm dung lượng trống trước (`volumeAvailableCapacityForImportantUsage`).
- Mỗi môi trường: Mở terminal, Dừng, Khởi động lại, Snapshot/Khôi phục, Xuất/Nhập `.tar.zst`, Đổi tên, Đặt mặc định,
  Xóa. Hiển thị CPU/RAM/dung lượng. `isExcludedFromBackup` cho thư mục image.
- Màn “Định tuyến lệnh”: xem/sửa ưu tiên từng lệnh (native/giả lập/remote), xem lệnh nào đang có ở đâu.

### L6 — Ổn định
- Về nền: guest tạm dừng, giữ trạng thái; tùy chọn “Giữ chạy nền” bằng `UIBackgroundModes audio` có sẵn (mặc định
  tắt, cảnh báo pin). App bị kill: fakefs/qcow2 nhất quán (sync định kỳ, journal), lần mở sau tự kiểm tra/sửa.
- Bộ nhớ: theo dõi `os_proc_available_memory()`, cảnh báo trước ngưỡng; engine giả lập chỉ khởi động khi cần
  (lệnh đầu tiên cần giả lập), tự tắt sau N phút rảnh (cấu hình được).
- `SelfTestRunner`: test native catalog, khởi động từng engine, pipe chéo, `apt --version`, đọc/ghi /workspace.

### L7 — Phát hành
- Kiểm tra tĩnh prompt v0.2.0 + test CI L1–L4 + build `iphoneos`/`iphonesimulator`.
- Phát hành v0.3.0; image + `environments.json` kèm release; README có bảng dung lượng/tốc độ đo thật
  (native vs giả lập vs VM).
```bash
gh workflow run build-ipa.yml --repo lorizenn-2710/AgentDeck-iOS -f release_version=0.3.0 -f publish_release=true
```

## 4. Mục tiêu dung lượng (ước lượng, thay bằng số đo trong `BENCH-LINUX.md`)
| Thành phần | Dung lượng |
|---|---|
| IPA: native catalog + iSH + QEMU | tăng ~100–200 MB |
| Alpine i386 base / Dev | ~10–30 MB / ~300–600 MB |
| Debian i386 minbase | ~200–400 MB |
| Debian arm64 VM | tải ~300–600 MB, ổ ảo 2–4 GB khi đã cài công cụ |
Image KHÔNG nằm trong IPA; chỉ tải khi người dùng tạo môi trường.

## 5. Quy tắc
- Kế thừa toàn bộ §2 prompt v0.2.0 (tra cứu trước, tiếng Việt, pitfalls Swift/XcodeGen, không entitlement, không
  TODO, trung thực kiểm chứng).
- Số tốc độ/dung lượng trong UI/README phải lấy từ đo CI hoặc phản hồi iPhone, ghi nguồn.
- Không gọi dịch vụ ngoài khi người dùng chưa bấm tải.
- “Đạt trên CI Linux (iSH CLI/QEMU)” ≠ “Đạt trên iPhone”; chỉ ghi đạt trên iPhone khi người dùng xác nhận.

## 6. Báo cáo cuối mỗi giai đoạn
```
GIAI ĐOẠN L<n>: <tên>
Files: <danh sách>
Nguồn tham chiếu: <owner/repo@commit:path>
Đo đạc: <lệnh → engine → thời gian/dung lượng trên CI>
Verified: <CI run id / test>
Chưa test trên iPhone: <liệt kê>
Rủi ro: <1 dòng>
Tiếp theo: <giai đoạn/lệnh>
```
