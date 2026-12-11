import Foundation
@preconcurrency import Dispatch

struct PythonRunResult {
    let stdout: String
    let stderr: String
    let exitCode: Int

    var combinedOutput: String {
        var parts: [String] = []
        if !stdout.isEmpty { parts.append(stdout.trimmingCharacters(in: .newlines)) }
        if !stderr.isEmpty { parts.append(stderr.trimmingCharacters(in: .newlines)) }
        return parts.joined(separator: "\n")
    }
}

// The bridge control uses an atomic flag. Python execution is confined to pyQueue.
extension PythonRunControl: @unchecked Sendable {}

final class PythonRuntimeService: @unchecked Sendable {
    let sitePackagesURL: URL
    let workspace: WorkspaceStore

    private let pyQueue = DispatchQueue(label: "com.astrix.agentdeck.cpython.serial", qos: .userInitiated)
    private let fm = FileManager.default

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        self.sitePackagesURL = workspace.rootURL
            .appendingPathComponent("lib", isDirectory: true)
            .appendingPathComponent("python3", isDirectory: true)
            .appendingPathComponent("site-packages", isDirectory: true)

        if !fm.fileExists(atPath: sitePackagesURL.path) {
            let backup = sitePackagesURL.deletingLastPathComponent().appendingPathComponent(".site-packages.previous")
            if fm.fileExists(atPath: backup.path) {
                try? fm.moveItem(at: backup, to: sitePackagesURL)
            } else {
                try? fm.createDirectory(at: sitePackagesURL, withIntermediateDirectories: true)
            }
        }
    }

    var isCompiledIn: Bool { true }
    var versionString: String { PythonBridge.pythonVersionString() }

    // A queued job can be cancelled independently of the active job.
    private func execute(
        mode: String, payload: String, workingDir: URL, argv: [String],
        env: [String: String] = [:], stdin: String? = nil, timeout: Double = 120
    ) async -> PythonRunResult {
        let control = PythonRunControl()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pyQueue.async {
                    let watchdog = DispatchWorkItem { control.cancel() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
                    defer { watchdog.cancel() }
                    if let error = PythonBridge.startupError(
                        resources: Bundle.main.resourcePath ?? Bundle.main.bundlePath, site: self.sitePackagesURL.path
                    ) {
                        continuation.resume(returning: PythonRunResult(stdout: "", stderr: error, exitCode: 127))
                        return
                    }
                    let result = PythonBridge.execute(
                        mode: mode, payload: payload, cwd: workingDir.path, argv: argv,
                        env: env, input: stdin ?? "", control: control
                    )
                    continuation.resume(returning: PythonRunResult(stdout: result.stdoutText, stderr: result.stderrText, exitCode: result.exitCode))
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    func runCode(
        _ code: String, workingDir: URL, argv: [String] = ["python3"],
        env: [String: String] = [:], stdin: String? = nil
    ) async -> PythonRunResult {
        await execute(mode: "code", payload: code, workingDir: workingDir, argv: argv, env: env, stdin: stdin)
    }

    func runScriptFile(
        _ scriptURL: URL, workingDir: URL, argv: [String],
        env: [String: String] = [:], stdin: String? = nil
    ) async -> PythonRunResult {
        await execute(mode: "file", payload: scriptURL.path, workingDir: workingDir, argv: argv, env: env, stdin: stdin)
    }

    func runModule(
        _ moduleName: String, args: [String], workingDir: URL,
        env: [String: String] = [:], stdin: String? = nil
    ) async -> PythonRunResult {
        await execute(mode: "module", payload: moduleName, workingDir: workingDir, argv: [moduleName] + args, env: env, stdin: stdin)
    }

    func pipInstall(specs: [String], workingDir: URL? = nil) async -> (output: String, succeeded: Bool) {
        let result = await pipInstallResult(specs: specs, workingDir: workingDir)
        return (result.combinedOutput, result.exitCode == 0)
    }

    func pipInstallResult(specs: [String], workingDir: URL? = nil) async -> PythonRunResult {
        guard !specs.isEmpty else {
            return PythonRunResult(stdout: "", stderr: "Usage: pip install <requirements> or pip install -r <file>", exitCode: 2)
        }
        let result = await runPackageManager("install", args: specs, workingDir: workingDir)
        guard result.exitCode != 0 else { return result }
        // On failure, run the layered doctor so the user sees whether the
        // problem is pip itself, TLS, the CA file, or PyPI reachability.
        let doctor = await runPackageManager("doctor", args: [], workingDir: workingDir)
        return PythonRunResult(
            stdout: result.combinedOutput + "\n— Chẩn đoán pip —\n" + doctor.combinedOutput,
            stderr: "",
            exitCode: result.exitCode
        )
    }

    func packageDoctor() async -> PythonRunResult {
        await runPackageManager("doctor", args: [])
    }

    /// tar/gzip run inside embedded CPython because iOS cannot exec binaries.
    func runShellTool(_ tool: String, args: [String], workingDir: URL) async -> PythonRunResult? {
        guard let program = Bundle.main.url(forResource: "agentdeck_shell", withExtension: "py") else {
            return nil
        }
        return await execute(
            mode: "file", payload: program.path, workingDir: workingDir,
            argv: [program.path, tool] + args, timeout: 120
        )
    }

    private func runPackageManager(_ action: String, args: [String], workingDir: URL? = nil) async -> PythonRunResult {
        guard let program = Bundle.main.url(forResource: "agentdeck_packages", withExtension: "py") else {
            return PythonRunResult(stdout: "", stderr: "Package manager resource is missing.", exitCode: 127)
        }
        return await execute(
            mode: "file", payload: program.path, workingDir: workingDir ?? workspace.filesRootURL,
            argv: [program.path, action, workspace.filesRootURL.path, sitePackagesURL.path] + args, timeout: 180
        )
    }

    func pipList() -> [(name: String, version: String)] {
        guard let items = try? fm.contentsOfDirectory(at: sitePackagesURL, includingPropertiesForKeys: nil) else {
            return []
        }
        var results: [(String, String)] = []
        for dir in items where dir.lastPathComponent.hasSuffix(".dist-info") {
            let metaURL = dir.appendingPathComponent("METADATA")
            guard let text = try? String(contentsOf: metaURL, encoding: .utf8) else { continue }
            var name = ""
            var version = ""
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("Name: ") && name.isEmpty {
                    name = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("Version: ") && version.isEmpty {
                    version = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                }
                if !name.isEmpty && !version.isEmpty { break }
            }
            if !name.isEmpty {
                results.append((name, version))
            }
        }
        return results.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    func pipShow(_ packageName: String) -> String? {
        let target = normalizePkgName(packageName)
        guard let items = try? fm.contentsOfDirectory(at: sitePackagesURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        for dir in items where dir.lastPathComponent.hasSuffix(".dist-info") {
            let metaURL = dir.appendingPathComponent("METADATA")
            guard let text = try? String(contentsOf: metaURL, encoding: .utf8) else { continue }
            let header = text.components(separatedBy: "\n\n").first ?? text
            for line in header.components(separatedBy: .newlines) where line.hasPrefix("Name: ") {
                let n = normalizePkgName(String(line.dropFirst(6)))
                if n == target {
                    return header
                }
            }
        }
        return nil
    }

    func pipUninstall(_ packageName: String) async -> (output: String, succeeded: Bool) {
        let result = await runPackageManager("uninstall", args: [packageName])
        return (result.combinedOutput, result.exitCode == 0)
    }

    /// Scans installed wheels' `*.dist-info/entry_points.txt` for `[console_scripts]`.
    func consoleScripts() -> [String: String] {
        guard let items = try? fm.contentsOfDirectory(at: sitePackagesURL, includingPropertiesForKeys: nil) else {
            return [:]
        }
        var scripts: [String: String] = [:]
        for dir in items where dir.lastPathComponent.hasSuffix(".dist-info") {
            let entryURL = dir.appendingPathComponent("entry_points.txt")
            guard let text = try? String(contentsOf: entryURL, encoding: .utf8) else { continue }
            var inConsoleSection = false
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    inConsoleSection = line == "[console_scripts]"
                    continue
                }
                guard inConsoleSection, let eq = line.firstIndex(of: "=") else { continue }
                let cmd = line[..<eq].trimmingCharacters(in: .whitespaces)
                let target = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if !cmd.isEmpty, target.contains(":") {
                    scripts[cmd] = target
                }
            }
        }
        return scripts
    }

    /// Executes a pip-installed `[console_scripts]` command inside embedded CPython 3.13.
    func runConsoleScript(
        command: String,
        args: [String],
        workingDir: URL,
        env: [String: String] = [:],
        stdin: String? = nil
    ) async -> PythonRunResult? {
        let map = consoleScripts()
        guard let target = map[command] else { return nil }
        let bootstrap = """
        import importlib, sys
        _target = sys.argv.pop(1)
        _mod_name, _attr_path = _target.split(':', 1)
        _mod = importlib.import_module(_mod_name)
        _fn = _mod
        for _part in _attr_path.split('.'):
            _fn = getattr(_fn, _part)
        _rc = _fn()
        if isinstance(_rc, int) and _rc != 0:
            sys.exit(_rc)
        """
        return await runCode(bootstrap, workingDir: workingDir, argv: [command, target] + args, env: env, stdin: stdin)
    }

    private func normalizePkgName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "[-_.]+", with: "-", options: .regularExpression)
    }
}
