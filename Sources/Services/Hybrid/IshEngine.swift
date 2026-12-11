import Foundation

/// Engine Linux i386 user-mode chạy trong tiến trình app qua iSH.
final class IshEngine: LinuxEngine, @unchecked Sendable {
    let id: String
    let kind: EngineKind = .emulated
    private let rootURL: URL
    private let workspaceURL: URL
    private let homeURL: URL
    private let startQueue = DispatchQueue(label: "com.astrix.agentdeck.ish.start")
    private let readQueue = DispatchQueue(label: "com.astrix.agentdeck.ish.read", qos: .userInitiated, attributes: .concurrent)
    private let cacheLock = NSLock()
    private var commandCache: [String: Bool] = [:]
    private var booted = false

    init(id: String, rootURL: URL, workspaceURL: URL, homeURL: URL) {
        self.id = id
        self.rootURL = rootURL
        self.workspaceURL = workspaceURL
        self.homeURL = homeURL
    }

    func boot() async throws {
        if booted { return }
        try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: true)
        let root = rootURL.path
        let workspace = workspaceURL.path
        let home = homeURL.path
        try FileManager.default.createDirectory(at: homeURL, withIntermediateDirectories: true)
        let result: Int32 = await withCheckedContinuation { continuation in
            startQueue.async {
                let value = root.withCString { rootPointer in
                    workspace.withCString { workspacePointer in
                        home.withCString { homePointer in
                            ish_bridge_boot(rootPointer, workspacePointer, homePointer)
                        }
                    }
                }
                continuation.resume(returning: value)
            }
        }
        guard result == 0 else {
            if result == -16 {
                throw HybridError.engineUnavailable("iSH đã boot với môi trường khác trong phiên này. Khởi động lại app để đổi môi trường mặc định.")
            }
            throw HybridError.engineUnavailable("Không khởi động được iSH (mã \(result)). Kiểm tra lại image trong Môi trường Linux.")
        }
        booted = true
    }

    func shutdown() async {
        await withCheckedContinuation { continuation in
            startQueue.async {
                ish_bridge_shutdown()
                continuation.resume()
            }
        }
    }

    func run(_ command: String, stdin: Data?, cwd: String, environment: [String: String]) async throws -> EngineResult {
        try await boot()
        let start = Date()
        let guestCwd = Self.guestPath(for: cwd)
        let guestReserved: Set<String> = ["PATH", "HOME", "SHELL", "TERM", "PREFIX", "PWD", "OLDPWD"]
        var exports = ""
        for (key, value) in environment.sorted(by: { $0.key < $1.key })
        where Self.validEnvironmentKey(key) && !guestReserved.contains(key) {
            exports += "export \(key)=\(ShellSyntax.quote(value)); "
        }
        let script = "\(exports)cd \(ShellSyntax.quote(guestCwd)) 2>/dev/null || cd /workspace; stty -echo 2>/dev/null; \(command)"
        let session = try await startSession(argv: ["/bin/sh", "-c", script], cols: 100, rows: 30)

        if let stdin, !stdin.isEmpty {
            stdin.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = ish_bridge_write(session, base, raw.count)
                }
            }
            var eot: UInt8 = 4
            _ = ish_bridge_write(session, &eot, 1)
        }

        let timeout = Date().addingTimeInterval(300)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                readQueue.async {
                var output = Data()
                var errors = Data()
                var buffer = [UInt8](repeating: 0, count: 8192)
                var deadlineHit = false
                while true {
                    let count = buffer.withUnsafeMutableBytes { raw in
                        ish_bridge_read_timeout(session, raw.baseAddress, raw.count, 250)
                    }
                    if count > 0 {
                        let chunk = Data(buffer.prefix(Int(count)))
                        if Self.isErrorStream(chunk) {
                            errors.append(chunk)
                        } else {
                            output.append(chunk)
                        }
                    } else if count == 0 {
                        break
                    } else if count == -2 {
                        if Date() > timeout {
                            deadlineHit = true
                            ish_bridge_hangup(session)
                            break
                        }
                    } else {
                        break
                    }
                }
                let rawStatus = ish_bridge_status(session)
                ish_bridge_release(session)
                let decoded = Self.decodeStatus(rawStatus)
                var result = EngineResult(
                    standardOutput: output,
                    standardError: errors,
                    status: deadlineHit ? 124 : decoded,
                    seconds: Date().timeIntervalSince(start),
                    engine: .emulated
                ).trimmingCR()
                if deadlineHit {
                    result.standardError.append(Data("\n[giả lập] Lệnh vượt quá 300 giây và đã bị dừng.".utf8))
                }
                    continuation.resume(returning: result)
                }
            }
        }, onCancel: {
            ish_bridge_hangup(session)
        })
    }

    func openInteractivePTY(cols: Int, rows: Int) async throws -> PTYSession {
        try await boot()
        let session = try await startSession(argv: ["/bin/sh"], cols: cols, rows: rows)
        return IshPTYSession(session: session, engine: self)
    }

    private func cachedContains(_ executable: String) -> Bool? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return commandCache[executable]
    }

    private func storeContains(_ executable: String, _ value: Bool) {
        cacheLock.lock()
        commandCache[executable] = value
        cacheLock.unlock()
    }

    func pathContains(_ executable: String) async -> Bool {
        if let cached = cachedContains(executable) { return cached }
        guard let result = try? await run("command -v \(ShellSyntax.quote(executable)) >/dev/null 2>&1", stdin: nil, cwd: "", environment: [:]) else {
            return false
        }
        let found = result.status == 0
        storeContains(executable, found)
        return found
    }

    func install(packages: [String]) async throws -> EngineResult {
        let mapped = packages.map { AlpinePackageMap.translate($0) }
        let result = try await run("apk add --no-cache \(mapped.map(ShellSyntax.quote).joined(separator: " "))", stdin: nil, cwd: "", environment: [:])
        invalidateCommandCache()
        return result
    }

    func invalidateCommandCache() {
        cacheLock.lock()
        commandCache.removeAll()
        cacheLock.unlock()
    }

    func startSession(argv: [String], cols: Int, rows: Int) async throws -> UInt64 {
        let session: UInt64 = await withCheckedContinuation { continuation in
            startQueue.async {
                var pointers: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) }
                defer { pointers.forEach { free($0) } }
                pointers.append(nil)
                let value: UInt64 = pointers.withUnsafeBufferPointer { buffer in
                    let raw = UnsafeRawPointer(buffer.baseAddress!)
                        .assumingMemoryBound(to: UnsafePointer<CChar>?.self)
                    return ish_bridge_start(raw, Int32(argv.count), Int32(max(20, cols)), Int32(max(10, rows)))
                }
                continuation.resume(returning: value)
            }
        }
        guard session != 0 else {
            throw HybridError.engineUnavailable("Không tạo được phiên iSH mới.")
        }
        return session
    }

    static func guestPath(for cwd: String) -> String {
        var value = cwd
        if value.hasPrefix("/Workspace") { value.removeFirst("/Workspace".count) }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return value.isEmpty ? "/workspace" : "/workspace/\(value)"
    }

    static func decodeStatus(_ raw: Int32) -> Int32 {
        if raw < 0 { return raw }
        let signal = raw & 0x7f
        if signal != 0 { return 128 + signal }
        return (raw >> 8) & 0xff
    }

    static func isErrorStream(_ data: Data) -> Bool {
        // PTY gộp stdout/stderr; giữ tất cả trong stdout để pipeline nhận đủ dữ liệu.
        _ = data
        return false
    }

    static func validEnvironmentKey(_ key: String) -> Bool {
        !key.isEmpty && key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

final class IshPTYSession: PTYSession {
    let id: UInt64
    private unowned let engine: IshEngine
    private let lock = NSLock()
    private var closed = false

    init(session: UInt64, engine: IshEngine) {
        self.id = session
        self.engine = engine
    }

    func read(maxBytes: Int) -> Data? {
        var buffer = [UInt8](repeating: 0, count: maxBytes)
        let count = buffer.withUnsafeMutableBytes { raw in
            ish_bridge_read_timeout(id, raw.baseAddress, raw.count, 150)
        }
        if count > 0 { return Data(buffer.prefix(Int(count))) }
        if count == 0 { return nil }
        return Data()
    }

    func write(_ data: Data) -> Int {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return 0 }
            return Int(ish_bridge_write(id, base, raw.count))
        }
    }

    func resize(cols: Int, rows: Int) {
        ish_bridge_resize(id, Int32(cols), Int32(rows))
    }

    func hangup() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        closed = true
        lock.unlock()
        ish_bridge_hangup(id)
    }

    var status: Int32 {
        IshEngine.decodeStatus(ish_bridge_status(id))
    }

    deinit {
        ish_bridge_release(id)
    }
}

enum AlpinePackageMap {
    static let table: [String: String] = [
        "build-essential": "build-base",
        "python3-pip": "py3-pip",
        "python3-dev": "python3-dev",
        "openssh-client": "openssh-client",
        "openssh-server": "openssh",
        "ca-certificates": "ca-certificates",
        "sqlite3": "sqlite",
        "libsqlite3-dev": "sqlite-dev",
        "gcc": "gcc",
        "g++": "g++",
        "make": "make",
        "git": "git",
        "curl": "curl",
        "wget": "wget",
        "vim": "vim",
        "nano": "nano",
        "tmux": "tmux",
        "htop": "htop",
        "file": "file",
        "less": "less",
        "jq": "jq",
        "zsh": "zsh",
        "bash": "bash",
        "coreutils": "coreutils",
        "python3": "python3",
        "nodejs": "nodejs",
        "npm": "npm",
    ]

    static func translate(_ name: String) -> String {
        if table[name] != nil { return table[name]! }
        if name.hasPrefix("py3-") || name.hasPrefix("linux-") { return name }
        return name
    }
}

enum HybridError: LocalizedError {
    case engineUnavailable(String)
    case noEnvironment
    case invalidPackage(String)

    var errorDescription: String? {
        switch self {
        case .engineUnavailable(let message): return message
        case .noEnvironment:
            return "Chưa có môi trường Linux. Vào Công cụ → Môi trường Linux để tạo Alpine (nhẹ hoặc Dev)."
        case .invalidPackage(let name):
            return "Không tìm thấy gói ‘\(name)’ trong kho Alpine i386. Dùng `apt search \(name)` để xem tên gần đúng."
        }
    }
}
