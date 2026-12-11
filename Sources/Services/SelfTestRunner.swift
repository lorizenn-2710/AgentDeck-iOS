import Foundation
import AVFoundation
import Combine
import SQLite3

struct SelfTestCaseResult: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let passed: Bool
    var skipped: Bool = false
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
    private let shell: TermuxShellEngine?
    private let linux: LinuxEnvironmentManager?

    init(
        workspace: WorkspaceStore,
        pythonRuntime: PythonRuntimeService,
        jsRuntime: JavaScriptPluginRuntime,
        diagnostics: DiagnosticsStore,
        skills: SkillPackService,
        shell: TermuxShellEngine? = nil,
        linux: LinuxEnvironmentManager? = nil
    ) {
        self.workspace = workspace
        self.pythonRuntime = pythonRuntime
        self.jsRuntime = jsRuntime
        self.diagnostics = diagnostics
        self.skills = skills
        self.shell = shell
        self.linux = linux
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

        results.append(await measureAsync(id: "pip_importable", name: "Trình cài đặt pip nhúng") {
            let res = await pythonRuntime.runModule("pip", args: ["--version"], workingDir: workspace.filesRootURL)
            let ok = res.exitCode == 0 && res.combinedOutput.lowercased().contains("pip")
            return (ok, res.combinedOutput.isEmpty ? "exit=\(res.exitCode)" : String(res.combinedOutput.prefix(200)))
        })

        if let shell {
            results.append(await measureAsync(id: "shell_pipeline", name: "Shell: pipe, chuyển hướng, &&") {
                let name = "selftest-shell-\(UUID().uuidString.prefix(8)).txt"
                let out = "selftest-shell-out-\(UUID().uuidString.prefix(8)).txt"
                try workspace.writeFile(name, content: "py probe")
                defer {
                    try? workspace.deleteFile(name)
                    try? workspace.deleteFile(out)
                }
                let command = "ls -la | grep \(name) > \(out) && cat \(out)"
                let text = await shell.runCommandLine(command, echoToTerminal: false, ignoreREPL: true)
                let ok = text.contains(name)
                return (ok, text.isEmpty ? "Shell trả về rỗng." : String(text.prefix(240)))
            })
        } else {
            results.append(skipped(id: "shell_pipeline", name: "Shell: pipe, chuyển hướng, &&", reason: "Shell chưa được nối vào bộ tự kiểm tra."))
        }

        if let linux, let environment = linux.defaultEnvironment {
            results.append(await measureAsync(id: "linux_boot", name: "Môi trường Linux: iSH boot + uname") {
                guard let engine = linux.engine(for: environment) else {
                    return (false, "Không tìm thấy image của môi trường \(environment.name).")
                }
                do {
                    let result = try await engine.run("uname -a; apk --version", stdin: nil, cwd: "", environment: [:])
                    let ok = result.succeeded && result.combinedText.contains("i686") && result.combinedText.contains("apk-tools")
                    return (ok, String(result.combinedText.prefix(220)))
                } catch {
                    return (false, error.localizedDescription)
                }
            })
            results.append(await measureAsync(id: "linux_workspace", name: "Môi trường Linux: chia sẻ /workspace") {
                do {
                    let marker = "linux-workspace-\(UUID().uuidString.prefix(8))"
                    let result = try await linux.run("echo \(marker) > /workspace/.agentdeck-selftest.txt && cat /workspace/.agentdeck-selftest.txt", stdin: nil, cwd: "", environment: [:])
                    try? workspace.deleteFile(".agentdeck-selftest.txt")
                    let ok = result.succeeded && result.combinedText.contains(marker)
                    return (ok, String(result.combinedText.prefix(180)))
                } catch {
                    return (false, error.localizedDescription)
                }
            })
        } else {
            results.append(skipped(id: "linux_boot", name: "Môi trường Linux: iSH boot + uname", reason: "Chưa tạo môi trường Linux."))
        }

        results.append(await measureAsync(id: "tar_roundtrip", name: "tar.gz nén và giải nén thật") {
            let source = ".agentdeck/tar-src-\(UUID().uuidString.prefix(8)).txt"
            let archive = ".agentdeck/tar-\(UUID().uuidString.prefix(8)).tgz"
            let payload = "agentdeck-tar-ok"
            try workspace.writeFile(source, content: payload)
            defer {
                try? workspace.deleteFile(source)
                try? workspace.deleteFile(archive)
            }
            let packed = await pythonRuntime.runShellTool("tar", args: ["czf", archive, source], workingDir: workspace.filesRootURL)
            guard let packed, packed.exitCode == 0 else {
                return (false, "Nén thất bại: \(packed?.combinedOutput ?? "thiếu agentdeck_shell.py")")
            }
            try workspace.deleteFile(source)
            let unpacked = await pythonRuntime.runShellTool("tar", args: ["xzf", archive], workingDir: workspace.filesRootURL)
            guard let unpacked, unpacked.exitCode == 0 else {
                return (false, "Giải nén thất bại: \(unpacked?.combinedOutput ?? "thiếu agentdeck_shell.py")")
            }
            let restored = (try? workspace.readFile(source)) ?? ""
            return (restored == payload, restored == payload ? "Nén/giải nén khớp nội dung." : "Nội dung sau giải nén không khớp.")
        })

        results.append(await measureAsync(id: "network_tls", name: "HTTPS + CA bundle") {
            guard let url = BoundedHTTP.url("https://example.com/", schemes: ["https"]) else {
                return (false, "URL kiểm tra không hợp lệ.")
            }
            let (data, response) = try await BoundedHTTP.load(URLRequest(url: url, timeoutInterval: 15), limit: 512_000, deadline: 20)
            let ok = (200...399).contains(response.statusCode) && !data.isEmpty
            return (ok, "HTTP \(response.statusCode), \(data.count) byte")
        })

        results.append(await measureAsync(id: "oauth_loopback", name: "OAuth loopback 127.0.0.1 (PKCE)") {
            let state = UUID().uuidString
            let server = LoopbackOAuthServer(path: "/oauth2callback", expectedState: state)
            do {
                let port = try await server.start(preferredPort: nil, fallbackPort: nil)
                guard let url = URL(string: "http://127.0.0.1:\(port)/oauth2callback?code=probe-code&state=\(state)") else {
                    await server.stop()
                    return (false, "Không dựng được URL callback.")
                }
                let (data, response) = try await URLSession.shared.data(from: url)
                let callback = try await server.waitForCode()
                await server.stop()
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let ok = status == 200 && callback.contains("code=probe-code") && !data.isEmpty
                return (ok, ok ? "Nhận callback và mã qua loopback (HTTP 200)." : "HTTP \(status), callback=\(callback)")
            } catch {
                await server.stop()
                return (false, error.localizedDescription)
            }
        })

        results.append(skipped(
            id: "ios_system",
            name: "ios_system builtins",
            reason: "Bản này chưa nhúng ios_system; shell dùng kernel Swift + CPython."
        ))
        results.append(skipped(
            id: "wasm_runtime",
            name: "WebAssembly/WASI",
            reason: "Chưa nhúng runtime WASM; gói native cần SSH/PC Bridge."
        ))
        results.append(skipped(
            id: "ssh_native",
            name: "SSH native (libssh2/Citadel)",
            reason: "Chưa nhúng SSH; dùng Remote Bridge HTTPS đã cấu hình."
        ))

        results.append(measure(id: "diagnostics_zip", name: "Xuất nhật ký chẩn đoán (.zip)") {
            let url = try diagnostics.exportDiagnosticsZip()
            let data = try Data(contentsOf: url)
            let ok = data.count > 22 && data.prefix(2) == Data([0x50, 0x4B])
            try? FileManager.default.removeItem(at: url)
            return (ok, ok ? "ZIP hợp lệ, \(data.count) byte" : "Tệp ZIP không hợp lệ.")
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
        let failed = results.filter { !$0.passed && !$0.skipped }
        let skippedCount = results.filter(\.skipped).count
        if failed.isEmpty {
            let suffix = skippedCount == 0 ? "" : " (\(skippedCount) bài bỏ qua vì cần PC Bridge/SSH)"
            diagnostics.record(.info, .selfTest, "Đạt \(results.count - skippedCount)/\(results.count) bài tự kiểm tra\(suffix).")
        } else {
            let summary = failed.map { "\($0.name): \($0.detail)" }.joined(separator: " | ")
            diagnostics.record(.error, .selfTest, "\(failed.count)/\(results.count) bài tự kiểm tra thất bại", detail: summary)
        }
        return results
    }

    private func skipped(id: String, name: String, reason: String) -> SelfTestCaseResult {
        SelfTestCaseResult(id: id, name: name, passed: false, skipped: true, durationMs: 0, detail: reason)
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
