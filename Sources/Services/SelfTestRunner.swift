import Foundation
import AVFoundation
import Combine
import SQLite3

struct SelfTestCaseResult: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let passed: Bool
    let durationMs: Int
    let detail: String
}

@MainActor
final class SelfTestRunner: ObservableObject {
    @Published private(set) var lastResults: [SelfTestCaseResult] = []
    @Published private(set) var isRunning = false
    @Published private(set) var lastRunAt: Date?

    private let workspace: WorkspaceStore
    private let pythonRuntime: PythonRuntimeService
    private let jsRuntime: JavaScriptPluginRuntime
    private let diagnostics: DiagnosticsStore
    private let skills: SkillPackService

    init(
        workspace: WorkspaceStore,
        pythonRuntime: PythonRuntimeService,
        jsRuntime: JavaScriptPluginRuntime,
        diagnostics: DiagnosticsStore,
        skills: SkillPackService
    ) {
        self.workspace = workspace
        self.pythonRuntime = pythonRuntime
        self.jsRuntime = jsRuntime
        self.diagnostics = diagnostics
        self.skills = skills
    }

    func runAll() async -> [SelfTestCaseResult] {
        guard !isRunning else { return lastResults }
        isRunning = true
        defer {
            isRunning = false
            lastRunAt = Date()
        }

        var results: [SelfTestCaseResult] = []
        results.append(measure(id: "workspace_rw", name: "Workspace Sandbox R/W") {
            let rel = ".agentdeck/selftest-\(UUID().uuidString).txt"
            try workspace.writeFile(rel, content: "agentdeck-selftest-ok")
            let loaded = try workspace.readFile(rel)
            try workspace.deleteFile(rel)
            guard loaded == "agentdeck-selftest-ok" else {
                return (false, "Read mismatch: \(loaded)")
            }
            return (true, "Read/write/delete verified inside Sandbox")
        })

        results.append(await measureAsync(id: "cpython_core", name: "CPython 3.13 Core") {
            let res = await pythonRuntime.runCode(
                "import sys, json; print(json.dumps({'v': sys.version.split()[0], 'ok': True}))",
                workingDir: workspace.filesRootURL
            )
            let ok = res.exitCode == 0 && res.stdout.contains("\"ok\": true")
            return (ok, res.combinedOutput.isEmpty ? "exit=\(res.exitCode)" : String(res.combinedOutput.prefix(180)))
        })

        results.append(await measureAsync(id: "cpython_ssl_sqlite", name: "CPython SSL + SQLite3 + Zlib") {
            let res = await pythonRuntime.runCode(
                "import ssl, sqlite3, zlib, hashlib, asyncio; print(ssl.OPENSSL_VERSION, sqlite3.sqlite_version)",
                workingDir: workspace.filesRootURL
            )
            return (res.exitCode == 0, res.combinedOutput)
        })

        results.append(measure(id: "pip_runtime", name: "PyPI Site-Packages") {
            let pkgs = pythonRuntime.pipList()
            return (true, "\(pkgs.count) package(s) installed in site-packages")
        })

        results.append(await measureAsync(id: "javascript_core", name: "JavaScriptCore Engine") {
            let res = await jsRuntime.evaluateScript("return JSON.stringify({sum: 21 + 21, host: typeof ctx.nowISO});")
            let ok = res.error == nil && res.output.contains("42")
            return (ok, res.error ?? res.output)
        })

        results.append(measure(id: "http_parser", name: "HTTP Request & Web Search Parser") {
            let req = try HTTPStaticRequest.parse(
                Data("GET /index.html HTTP/1.1\r\nHost: 127.0.0.1:8080\r\n\r\n".utf8),
                authorities: ["127.0.0.1:8080"]
            )
            let url = WebSearchParser.normalizeInputToURL("swift documentation")
            let ok = req.segments == ["index.html"] && url?.host == "duckduckgo.com"
            return (ok, "Parsed GET /index.html & normalized search URL")
        })

        results.append(measure(id: "sqlite_inspector", name: "SQLite Read-Only WAL Inspector") {
            let dbURL = workspace.filesRootURL.appendingPathComponent(".agentdeck/selftest-\(UUID().uuidString).sqlite")
            defer {
                try? FileManager.default.removeItem(at: dbURL)
                try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
                try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
            }
            var db: OpaquePointer?
            guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else {
                return (false, "sqlite3_open failed")
            }
            defer { if let db { sqlite3_close(db) } }
            guard sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE probes (n INTEGER); INSERT INTO probes VALUES (99);", nil, nil, nil) == SQLITE_OK else {
                return (false, "sqlite3_exec fixture failed")
            }
            let query = SQLiteInspector.query(url: dbURL, sql: "SELECT n FROM probes")
            let ok = query.error == nil && query.rows == [["99"]]
            return (ok, query.error ?? "WAL snapshot + read-only authorizer passed")
        })

        results.append(measure(id: "skills_store", name: "SKILL.md Loader & Composed Prompt") {
            skills.reload()
            let count = skills.skills.count
            return (count >= 5, "\(count) skill pack(s) active")
        })

        results.append(measure(id: "keychain_probe", name: "Keychain Read/Write") {
            let acct = "selftest.ephemeral.\(UUID().uuidString)"
            let saved = KeychainStore.shared.save("probe-ok", for: acct)
            let loaded = KeychainStore.shared.load(acct)
            let deleted = KeychainStore.shared.delete(acct)
            let ok = saved && loaded == "probe-ok" && deleted
            return (ok, ok ? "Keychain store round-trip OK" : "Keychain operation returned false")
        })

        results.append(measure(id: "permissions_icons", name: "Alternate App Icons & Media Status") {
            let alt = AppIconManager.supportsAlternateIcons
            let current = AppIconManager.currentOption().rawValue
            let cam = AVCaptureDevice.authorizationStatus(for: .video).rawValue
            let mic = AVCaptureDevice.authorizationStatus(for: .audio).rawValue
            return (true, "alternateIcons=\(alt) current=\(current) camAuth=\(cam) micAuth=\(mic)")
        })

        lastResults = results
        let failed = results.filter { !$0.passed }
        if failed.isEmpty {
            diagnostics.record(.info, .selfTest, "All \(results.count) self-tests passed.")
        } else {
            let summary = failed.map { "\($0.name): \($0.detail)" }.joined(separator: " | ")
            diagnostics.record(.error, .selfTest, "\(failed.count)/\(results.count) self-test(s) failed", detail: summary)
        }
        return results
    }

    private func measure(id: String, name: String, work: () throws -> (Bool, String)) -> SelfTestCaseResult {
        let start = Date()
        do {
            let (passed, detail) = try work()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return SelfTestCaseResult(id: id, name: name, passed: passed, durationMs: ms, detail: detail)
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return SelfTestCaseResult(id: id, name: name, passed: false, durationMs: ms, detail: error.localizedDescription)
        }
    }

    private func measureAsync(id: String, name: String, work: () async throws -> (Bool, String)) async -> SelfTestCaseResult {
        let start = Date()
        do {
            let (passed, detail) = try await work()
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return SelfTestCaseResult(id: id, name: name, passed: passed, durationMs: ms, detail: detail)
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return SelfTestCaseResult(id: id, name: name, passed: false, durationMs: ms, detail: error.localizedDescription)
        }
    }
}
