import Foundation

/// Tầng native: ios_system + framework lệnh đã ký trong IPA.
final class NativeShellEngine: LinuxEngine, @unchecked Sendable {
    let id = "native"
    let kind: EngineKind = .native
    private let workspaceURL: URL
    private let environment: [String: String]

    init(workspaceURL: URL, environment: [String: String]) {
        self.workspaceURL = workspaceURL
        self.environment = environment
    }

    var isAvailable: Bool { IosSystemBridge.isAvailable() }

    func boot() async throws {
        guard isAvailable else { throw HybridError.engineUnavailable("Bản build không nhúng ios_system.") }
    }

    func shutdown() async {}

    func run(_ command: String, stdin: Data?, cwd: String, environment: [String: String]) async throws -> EngineResult {
        guard isAvailable else {
            throw HybridError.engineUnavailable("Bản build này không nhúng ios_system. Chạy scripts/fetch_ios_system.sh rồi build lại.")
        }
        let start = Date()
        var merged = self.environment
        for (key, value) in environment { merged[key] = value }
        merged["PWD"] = workspaceURL.path
        let home = workspaceURL.deletingLastPathComponent().appendingPathComponent("home")
        merged["HOME"] = home.path
        merged["PATH"] = [home.appendingPathComponent(".agentdeck/bin").path, workspaceURL.path,
                          "/bin", "/usr/bin", "/usr/local/bin"].joined(separator: ":")
        if let certificate = Bundle.main.path(forResource: "cacert", ofType: "pem") {
            merged["SSL_CERT_FILE"] = certificate
            merged["CURL_CA_BUNDLE"] = certificate
        }
        let directory = cwd.isEmpty ? workspaceURL : workspaceURL.appendingPathComponent(cwd, isDirectory: true)
        let result = IosSystemBridge.runCommand(
            command,
            inputData: stdin,
            workspacePath: workspaceURL.path,
            workingDirectory: directory.path,
            environment: merged
        )
        if !result.available {
            throw HybridError.engineUnavailable(result.failureReason.isEmpty ? "ios_system không chạy được." : result.failureReason)
        }
        if let stderr = String(data: result.standardError, encoding: .utf8),
           stderr.contains("command not found"), result.status != 0 {
            throw HybridError.engineUnavailable("ios_system không có lệnh này trong bản build hiện tại.")
        }
        return EngineResult(
            standardOutput: result.standardOutput,
            standardError: result.standardError,
            status: result.status,
            seconds: Date().timeIntervalSince(start),
            engine: .native
        ).trimmingCR()
    }

    func openInteractivePTY(cols: Int, rows: Int) async throws -> PTYSession {
        throw HybridError.engineUnavailable("Lệnh tương tác native chưa hỗ trợ PTY; dùng `emu <lệnh>` hoặc môi trường Linux.")
    }

    func pathContains(_ executable: String) async -> Bool {
        IosSystemBridge.commandNames().contains(executable)
    }

    func install(packages: [String]) async throws -> EngineResult {
        throw HybridError.engineUnavailable("Cài gói phải chạy trong môi trường Linux (apt).")
    }
}
