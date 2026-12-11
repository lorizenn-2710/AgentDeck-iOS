import Foundation

enum EngineKind: String, Codable, CaseIterable {
    case native
    case emulated
    case remote

    var label: String {
        switch self {
        case .native: return "native"
        case .emulated: return "giả lập"
        case .remote: return "remote"
        }
    }
}

struct EngineResult {
    var standardOutput: Data
    var standardError: Data
    var status: Int32
    var seconds: Double
    var engine: EngineKind

    var succeeded: Bool { status == 0 }

    var outputText: String {
        String(data: standardOutput, encoding: .utf8) ?? ""
    }

    var errorText: String {
        String(data: standardError, encoding: .utf8) ?? ""
    }

    var combinedText: String {
        let out = outputText
        let err = errorText
        if out.isEmpty { return err }
        if err.isEmpty { return out }
        return out + (out.hasSuffix("\n") ? "" : "\n") + err
    }

    var exitDescription: String {
        if status >= 128 { return "tín hiệu \(status - 128)" }
        return "mã \(status)"
    }

    func trimmingCR() -> EngineResult {
        var copy = self
        copy.standardOutput = Data(outputText.replacingOccurrences(of: "\r\n", with: "\n").utf8)
        copy.standardError = Data(errorText.replacingOccurrences(of: "\r\n", with: "\n").utf8)
        return copy
    }
}

protocol PTYSession: AnyObject {
    var id: UInt64 { get }
    func read(maxBytes: Int) -> Data?
    func write(_ data: Data) -> Int
    func resize(cols: Int, rows: Int)
    func hangup()
    var status: Int32 { get }
}

protocol LinuxEngine: AnyObject {
    var id: String { get }
    var kind: EngineKind { get }
    func boot() async throws
    func shutdown() async
    func run(_ command: String, stdin: Data?, cwd: String, environment: [String: String]) async throws -> EngineResult
    func openInteractivePTY(cols: Int, rows: Int) async throws -> PTYSession
    func pathContains(_ executable: String) async -> Bool
    func install(packages: [String]) async throws -> EngineResult
}
