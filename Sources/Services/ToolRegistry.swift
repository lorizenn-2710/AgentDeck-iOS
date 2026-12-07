import Foundation
import UIKit

struct ToolDefinition {
    let name: String
    let description: String
    let parametersSchema: [String: Any]
}

@MainActor
final class ToolRegistry {
    private let workspace: WorkspaceStore
    private let pythonRuntime: PythonRuntimeService
    private let jsRuntime: JavaScriptPluginRuntime
    private let camera: BlackoutCameraService
    private let webServer: WebDevServerService
    private let audio: AudioRecorderService
    private let audit: AuditLogger
    private let approval: AgentApproval
    private let pluginsProvider: () -> [JSToolPlugin]
    private let shellExecutor: ((String) async -> (String, Bool))?

    init(
        workspace: WorkspaceStore,
        pythonRuntime: PythonRuntimeService,
        jsRuntime: JavaScriptPluginRuntime,
        camera: BlackoutCameraService,
        webServer: WebDevServerService,
        audio: AudioRecorderService,
        audit: AuditLogger,
        approval: AgentApproval,
        pluginsProvider: @escaping () -> [JSToolPlugin],
        shellExecutor: ((String) async -> (String, Bool))? = nil
    ) {
        self.workspace = workspace
        self.pythonRuntime = pythonRuntime
        self.jsRuntime = jsRuntime
        self.camera = camera
        self.webServer = webServer
        self.audio = audio
        self.audit = audit
        self.approval = approval
        self.pluginsProvider = pluginsProvider
        self.shellExecutor = shellExecutor
    }

    func allToolDefinitions(allowedNames: Set<String>?) -> [ToolDefinition] {
        var defs: [ToolDefinition] = [
            ToolDefinition(
                name: "sh",
                description: "Execute a Termux-style sandbox shell command (supports pipes |, >, >>, &&, python3, pip, git, grep, sed, diff, zip, pkg, cam, node/js).",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "command": ["type": "string", "description": "Shell command line to run inside Workspace"]
                    ],
                    "required": ["command"]
                ]
            ),
            ToolDefinition(
                name: "run_python",
                description: "Execute real embedded CPython 3.13 code or a .py script file inside Workspace and return stdout, stderr, and exit_code.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "code": ["type": "string", "description": "Inline Python 3 source code to run"],
                        "file": ["type": "string", "description": "Relative path to a .py script file in Workspace (alternative to code)"],
                        "args": ["type": "string", "description": "Optional space-separated CLI arguments for sys.argv"]
                    ]
                ]
            ),
            ToolDefinition(
                name: "pip_install",
                description: "Download and install a pure-Python package from PyPI into site-packages (with SHA-256 verification).",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "package": ["type": "string", "description": "PyPI package spec, e.g. 'requests' or 'pyyaml==6.0.2'"]
                    ],
                    "required": ["package"]
                ]
            ),
            ToolDefinition(
                name: "list_files",
                description: "List files and directories inside the Workspace sandbox.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "dir": ["type": "string", "description": "Relative directory path (empty for workspace root)"]
                    ]
                ]
            ),
            ToolDefinition(
                name: "glob_files",
                description: "Recursively find workspace files matching a wildcard pattern (e.g. '*.py', '*.json', 'src/*').",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "pattern": ["type": "string", "description": "Glob pattern such as '*.py' or '*test*'"]
                    ],
                    "required": ["pattern"]
                ]
            ),
            ToolDefinition(
                name: "grep_search",
                description: "Recursively search text across workspace files and return matching file:line entries.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Case-insensitive search text"],
                        "path": ["type": "string", "description": "Optional relative subdirectory or file filter"]
                    ],
                    "required": ["query"]
                ]
            ),
            ToolDefinition(
                name: "read_file",
                description: "Read UTF-8 text content of a file in Workspace with line numbers and optional line range.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside Workspace"],
                        "start_line": ["type": "integer", "description": "Optional 1-based start line"],
                        "end_line": ["type": "integer", "description": "Optional 1-based end line"]
                    ],
                    "required": ["path"]
                ]
            ),
            ToolDefinition(
                name: "write_file",
                description: "Create or overwrite a UTF-8 file in Workspace.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path"],
                        "content": ["type": "string", "description": "Full text content to write"]
                    ],
                    "required": ["path", "content"]
                ]
            ),
            ToolDefinition(
                name: "edit_file",
                description: "Patch an existing file in Workspace by replacing an exact target snippet with replacement text.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path"],
                        "target": ["type": "string", "description": "Exact existing text to replace"],
                        "replacement": ["type": "string", "description": "Replacement text"]
                    ],
                    "required": ["path", "target", "replacement"]
                ]
            ),
            ToolDefinition(
                name: "delete_file",
                description: "Delete a file or directory in Workspace.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative path to delete"]
                    ],
                    "required": ["path"]
                ]
            ),
            ToolDefinition(
                name: "kv_get",
                description: "Read a persistent memory value by key.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "key": ["type": "string", "description": "Memory key"]
                    ],
                    "required": ["key"]
                ]
            ),
            ToolDefinition(
                name: "kv_set",
                description: "Store a persistent memory key-value pair.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "key": ["type": "string", "description": "Memory key"],
                        "value": ["type": "string", "description": "Value to store"]
                    ],
                    "required": ["key", "value"]
                ]
            ),
            ToolDefinition(
                name: "http_request",
                description: "Perform an HTTP/HTTPS request (GET, POST, PUT, DELETE) and return status and response body.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "Full http/https URL"],
                        "method": ["type": "string", "description": "HTTP method (GET, POST, PUT, DELETE)"],
                        "body": ["type": "string", "description": "Optional request body"]
                    ],
                    "required": ["url"]
                ]
            ),
            ToolDefinition(
                name: "eval_js",
                description: "Execute JavaScript (ES6) in the built-in JavaScriptCore sandbox with ctx helpers.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "code": ["type": "string", "description": "JavaScript body; return a value or use console.log"]
                    ],
                    "required": ["code"]
                ]
            ),
            ToolDefinition(
                name: "web_server",
                description: "Read status, start a loopback-only static server, or stop it. Starting or stopping requires approval.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "description": "status, start or stop"],
                        "path": ["type": "string", "description": "Relative workspace directory. Empty uses Workspace."],
                        "port": ["type": "integer", "description": "Loopback port. Default 8080."]
                    ],
                    "required": ["action"]
                ]
            ),
            ToolDefinition(
                name: "inspect_file",
                description: "Inspect a regular workspace file for SHA-256, Mach-O metadata, plist format or SQLite tables.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative workspace file"]
                    ],
                    "required": ["path"]
                ]
            ),
            ToolDefinition(
                name: "audio_transcribe",
                description: "Transcribe an Audio Studio clip on-device after approval. The result will be shared with the selected AI provider.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "clip": ["type": "string", "description": "Exact Audio Studio filename from the user"],
                        "locale": ["type": "string", "description": "vi-VN or en-US. Default vi-VN."]
                    ],
                    "required": ["clip"]
                ]
            ),
            ToolDefinition(
                name: "ocr_image",
                description: "Read a workspace image using offline Vision after approval.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative workspace image file"]
                    ],
                    "required": ["path"]
                ]
            ),
            ToolDefinition(
                name: "web_pkg_install",
                description: "Download a jsDelivr npm asset to the workspace after approval.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "package": ["type": "string", "description": "npm package, version and optional asset path. No URLs."],
                        "path": ["type": "string", "description": "Workspace destination directory. Defaults to vendor."]
                    ],
                    "required": ["package"]
                ]
            ),
            ToolDefinition(
                name: "device_status",
                description: "Return iOS version, Python version, battery level, available storage, and workspace stats.",
                parametersSchema: ["type": "object", "properties": [:]]
            ),
            ToolDefinition(
                name: "camera_status",
                description: "Return current Blackout Cam state, lens, FPS, elapsed seconds, and saved recordings count.",
                parametersSchema: ["type": "object", "properties": [:]]
            ),
            ToolDefinition(
                name: "start_blackout_recording",
                description: "Start video recording using Blackout Cam with OLED pure-black screen curtain.",
                parametersSchema: [
                    "type": "object",
                    "properties": [
                        "blackout": ["type": "boolean", "description": "Enable OLED blackout curtain (default true)"]
                    ]
                ]
            ),
            ToolDefinition(
                name: "stop_recording",
                description: "Stop active Blackout Cam recording and save the video file.",
                parametersSchema: ["type": "object", "properties": [:]]
            ),
            ToolDefinition(
                name: "list_recordings",
                description: "List saved video recordings in the local vault with file names, sizes, and durations.",
                parametersSchema: ["type": "object", "properties": [:]]
            )
        ]

        for plugin in pluginsProvider() where plugin.isEnabled {
            guard plugin.name.range(of: "^[A-Za-z_][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil,
                  !defs.contains(where: { $0.name == plugin.name }) else { continue }
            var props: [String: Any] = [:]
            var required: [String] = []
            for p in plugin.parameters {
                props[p.name] = ["type": p.type, "description": p.description]
                if p.required { required.append(p.name) }
            }
            var schema: [String: Any] = ["type": "object", "properties": props]
            if !required.isEmpty { schema["required"] = required }
            defs.append(ToolDefinition(name: plugin.name, description: "[JS Plugin] \(plugin.description)", parametersSchema: schema))
        }

        if let allowedNames { return defs.filter { allowedNames.contains($0.name) } }
        return defs
    }

    func openAIToolsPayload(allowedNames: Set<String>?) -> [[String: Any]] {
        allToolDefinitions(allowedNames: allowedNames).map { def in
            [
                "type": "function",
                "function": [
                    "name": def.name,
                    "description": def.description,
                    "parameters": def.parametersSchema
                ]
            ]
        }
    }

    func geminiFunctionDeclarations(allowedNames: Set<String>?) -> [[String: Any]] {
        allToolDefinitions(allowedNames: allowedNames).map { def in
            var decl: [String: Any] = [
                "name": def.name,
                "description": def.description
            ]
            if let props = def.parametersSchema["properties"] as? [String: Any], !props.isEmpty {
                decl["parameters"] = toGeminiSchema(def.parametersSchema)
            }
            return decl
        }
    }

    private func toGeminiSchema(_ schema: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        if let t = schema["type"] as? String {
            out["type"] = t.uppercased()
        }
        if let d = schema["description"] as? String {
            out["description"] = d
        }
        if let req = schema["required"] as? [String], !req.isEmpty {
            out["required"] = req
        }
        if let props = schema["properties"] as? [String: [String: Any]] {
            var converted: [String: Any] = [:]
            for (k, v) in props {
                converted[k] = toGeminiSchema(v)
            }
            out["properties"] = converted
        }
        return out
    }

    func execute(name: String, argumentsJSON: String, allowedNames: Set<String>) async -> ToolCallRecord {
        func rejected(_ message: String) -> ToolCallRecord {
            ToolCallRecord(id: UUID().uuidString, name: name, argumentsJSON: argumentsJSON,
                           output: AgentTurnPolicy.diagnostic(message, succeeded: false), succeeded: false, durationMs: 0)
        }
        guard !Task.isCancelled else { return rejected("Cancelled.") }
        guard allToolDefinitions(allowedNames: allowedNames).contains(where: { $0.name == name }) else {
            return rejected("Tool is disabled for this agent.")
        }
        guard let args = parseArgs(argumentsJSON) else { return rejected("Tool arguments must be a JSON object.") }
        let path = args["path"] as? String ?? ""
        let webAction = args["action"] as? String ?? "status"
        if name == "web_server" {
            guard ["status", "start", "stop"].contains(webAction),
                  Set(args.keys).isSubset(of: Set(["action", "path", "port"])) else {
                return rejected("Use status, start, or stop. The agent server binds only to loopback.")
            }
            if args["port"] != nil {
                guard let port = args["port"] as? Int, (1...65_535).contains(port) else {
                    return rejected("Invalid server port.")
                }
            }
        }
        if name == "web_pkg_install" {
            guard let spec = args["package"] as? String, WebPackageInstaller.source(for: spec) != nil else {
                return rejected("Use an npm package spec from cdn.jsdelivr.net.")
            }
        }
        let httpsURL = name == "http_request" ? BoundedHTTP.url(args["url"] as? String ?? "", schemes: ["https"]) : nil
        if name == "http_request", httpsURL == nil { return rejected("A valid HTTPS URL is required.") }
        var diff: String?
        var previous: String?
        var patched: String?
        if name == "edit_file" {
            do {
                let original = try workspace.readFile(path)
                guard let target = args["target"] as? String, !target.isEmpty,
                      let replacement = args["replacement"] as? String,
                      let hit = original.range(of: target, options: .literal),
                      original.range(of: target, options: .literal, range: hit.upperBound..<original.endIndex) == nil else {
                    return rejected("Edit target must match exactly once.")
                }
                let updated = original.replacingCharacters(in: hit, with: replacement)
                previous = original
                patched = updated
                diff = LocalGitService.simpleUnifiedDiff(oldName: "a/\(path)", newName: "b/\(path)", oldText: original, newText: updated)
            } catch { return rejected(error.localizedDescription) }
        }
        let existingFile = (try? workspace.resolveWorkspacePath(path)).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let plugin = pluginsProvider().contains { $0.name == name }
        let alwaysAsk = plugin || [
            "start_blackout_recording", "stop_recording", "http_request", "audio_transcribe", "ocr_image",
            "web_pkg_install", "sh", "run_python", "eval_js", "pip_install"
        ].contains(name) || (name == "web_server" && webAction != "status")
        let risky = alwaysAsk || ["delete_file", "edit_file", "kv_set"].contains(name) || (name == "write_file" && existingFile)
        if risky {
            var detail = diff ?? argumentsJSON
            if name == "web_pkg_install" { detail = "Source: https://cdn.jsdelivr.net/npm/\n" + detail }
            if name == "web_server" { detail = "Start is restricted to 127.0.0.1.\n" + detail }
            if name == "audio_transcribe" || name == "ocr_image" {
                detail = "Recognition runs on-device. The resulting text is sent back to the selected agent provider.\n" + detail
            }
            guard await approval.authorize(title: name, detail: detail, always: alwaysAsk),
                  !Task.isCancelled else { return rejected("Action declined or cancelled.") }
        }
        let start = Date()
        var output = ""
        var succeeded = true
        var exitCode: Int?

        switch name {
        case "sh":
            let cmd = args["command"] as? String ?? ""
            if let exec = shellExecutor {
                (output, succeeded) = await exec(cmd)
                exitCode = succeeded ? 0 : 1
            } else {
                output = "Shell bridge unavailable."
                succeeded = false
            }

        case "run_python":
            let inlineCode = args["code"] as? String ?? ""
            let filePath = args["file"] as? String ?? ""
            let extraArgs = (args["args"] as? String ?? "")
                .split(separator: " ")
                .map(String.init)
            if !filePath.isEmpty {
                do {
                    let url = try workspace.resolveWorkspacePath(filePath)
                    let res = await pythonRuntime.runScriptFile(url, workingDir: workspace.filesRootURL, argv: [filePath] + extraArgs)
                    exitCode = res.exitCode
                    output = res.combinedOutput
                    succeeded = (res.exitCode == 0)
                } catch {
                    output = "Error: \(error.localizedDescription)"
                    succeeded = false
                }
            } else if !inlineCode.isEmpty {
                let res = await pythonRuntime.runCode(inlineCode, workingDir: workspace.filesRootURL, argv: ["python3"] + extraArgs)
                exitCode = res.exitCode
                output = res.combinedOutput
                succeeded = (res.exitCode == 0)
            } else {
                output = "Error: provide either 'code' or 'file'."
                succeeded = false
            }

        case "pip_install":
            let pkg = args["package"] as? String ?? ""
            let res = await pythonRuntime.pipInstallResult(specs: [pkg])
            output = res.combinedOutput
            exitCode = res.exitCode
            succeeded = res.exitCode == 0

        case "list_files":
            let dir = args["dir"] as? String ?? ""
            do {
                let items = try workspace.listFiles(in: dir)
                if items.isEmpty {
                    output = "(empty directory)"
                } else {
                    output = items.map { "\($0.isDirectory ? "[DIR] " : "")\($0.relativePath) (\($0.sizeBytes) B)" }.joined(separator: "\n")
                }
            } catch {
                output = "Error: \(error.localizedDescription)"
                succeeded = false
            }

        case "glob_files":
            let pattern = args["pattern"] as? String ?? "*"
            let all = workspace.listAllFilesRecursive().filter { !$0.isDirectory }
            let regex = globToRegex(pattern)
            let matches = all.filter { item in
                let target = item.relativePath
                if let rx = regex {
                    let range = NSRange(target.startIndex..<target.endIndex, in: target)
                    let nameRange = NSRange(item.name.startIndex..<item.name.endIndex, in: item.name)
                    return rx.firstMatch(in: target, range: range) != nil || rx.firstMatch(in: item.name, range: nameRange) != nil
                }
                return target.localizedCaseInsensitiveContains(pattern)
            }
            output = matches.isEmpty ? "(no files matched '\(pattern)')" : matches.map(\.relativePath).joined(separator: "\n")

        case "grep_search":
            let query = args["query"] as? String ?? ""
            let pathFilter = args["path"] as? String ?? ""
            let files = workspace.listAllFilesRecursive().filter {
                !$0.isDirectory && (pathFilter.isEmpty || $0.relativePath.hasPrefix(pathFilter))
            }
            var hits: [String] = []
            for f in files {
                guard f.sizeBytes < 2_000_000, let content = try? workspace.readFile(f.relativePath) else { continue }
                for (idx, line) in content.components(separatedBy: .newlines).enumerated() {
                    if line.localizedCaseInsensitiveContains(query) {
                        hits.append("\(f.relativePath):\(idx + 1): \(line)")
                        if hits.count >= 80 { break }
                    }
                }
                if hits.count >= 80 { break }
            }
            output = hits.isEmpty ? "(no matches for '\(query)')" : hits.joined(separator: "\n")

        case "read_file":
            let path = args["path"] as? String ?? ""
            let startLine = args["start_line"] as? Int
            let endLine = args["end_line"] as? Int
            do {
                let text = try workspace.readFile(path)
                let lines = text.components(separatedBy: .newlines)
                let s = max(1, startLine ?? 1)
                let e = min(lines.count, endLine ?? lines.count)
                if s <= e && !lines.isEmpty {
                    output = (s...e).map { "\($0): \(lines[$0 - 1])" }.joined(separator: "\n")
                } else {
                    output = ""
                }
            } catch {
                output = "Error: \(error.localizedDescription)"
                succeeded = false
            }

        case "write_file":
            let path = args["path"] as? String ?? ""
            let content = args["content"] as? String ?? ""
            do {
                if existingFile {
                    try workspace.writeFile(path, content: content)
                } else {
                    try workspace.createFile(path, content: content)
                }
                output = "Wrote \(content.utf8.count) bytes to \(path)"
            } catch {
                output = "Error: \(error.localizedDescription)"
                succeeded = false
            }

        case "edit_file":
            do {
                guard let previous, let patched else { return rejected("Invalid edit.") }
                try workspace.replaceFile(path, expected: previous, content: patched)
                output = diff ?? "File updated."
            } catch {
                return rejected(error.localizedDescription)
            }

        case "delete_file":
            let path = args["path"] as? String ?? ""
            do {
                try workspace.deleteFile(path)
                output = "Deleted \(path)"
            } catch {
                output = "Error: \(error.localizedDescription)"
                succeeded = false
            }

        case "kv_get":
            let key = args["key"] as? String ?? ""
            output = workspace.kvGet(key) ?? "(null)"

        case "kv_set":
            let key = args["key"] as? String ?? ""
            let value = args["value"] as? String ?? ""
            workspace.kvSet(key, value: value)
            output = "Saved key '\(key)'"

        case "http_request":
            guard let httpsURL else { return rejected("Invalid HTTPS URL.") }
            let method = (args["method"] as? String ?? "GET").uppercased()
            let body = args["body"] as? String
            let result = await performHTTP(url: httpsURL, method: method, body: body)
            output = result.output
            succeeded = result.succeeded

        case "eval_js":
            let code = args["code"] as? String ?? ""
            let res = await jsRuntime.evaluateScript(code)
            if let err = res.error {
                output = "JS Error: \(err)"
                succeeded = false
            } else {
                var parts: [String] = []
                if !res.logs.isEmpty { parts.append("logs:\n" + res.logs.joined(separator: "\n")) }
                if !res.output.isEmpty { parts.append(res.output) }
                output = parts.isEmpty ? "(undefined)" : parts.joined(separator: "\n")
            }

        case "web_server":
            switch webAction {
            case "start":
                let port = UInt16(exactly: args["port"] as? Int ?? 8_080) ?? 8_080
                (output, succeeded) = await webServer.startAndWait(relativeDir: path, port: port)
            case "stop":
                webServer.stop()
                output = webServer.statusMessage
            default:
                output = webServer.statusMessage
            }

        case "inspect_file":
            guard !path.isEmpty else { return rejected("Provide a workspace file path.") }
            do {
                let url = try workspace.resolveWorkspacePath(path)
                output = try await FileInspectorService.summary(url: url, path: path)
            } catch { return rejected(error.localizedDescription) }

        case "audio_transcribe":
            let locale = args["locale"] as? String ?? "vi-VN"
            guard ["vi-VN", "en-US"].contains(locale), let name = args["clip"] as? String else {
                return rejected("Provide one exact clip filename and a supported locale.")
            }
            audio.refreshClips()
            guard let clip = audio.clips.first(where: { $0.fileName == name }) else {
                return rejected("Audio Studio clip not found.")
            }
            do {
                output = try await audio.transcribe(clip, localeIdentifier: locale)
            } catch { return rejected(error.localizedDescription) }

        case "ocr_image":
            do {
                let url = try workspace.resolveWorkspacePath(path)
                try WorkspaceStore.requireRegularFile(url)
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 30_000_001) ?? Data()
                let image = try VisionOCRService.thumbnail(from: data)
                let text = try await VisionOCRService.recognizeText(in: image)
                output = text.isEmpty ? "(No text detected)" : text
            } catch { return rejected(error.localizedDescription) }

        case "web_pkg_install":
            do {
                output = try await WebPackageInstaller.install(spec: args["package"] as? String ?? "", directory: path, workspace: workspace)
            } catch { return rejected(error.localizedDescription) }

        case "device_status":
            output = buildDeviceStatusJSON()

        case "camera_status":
            output = camera.statusSummaryJSON()

        case "start_blackout_recording":
            let blackout = (args["blackout"] as? Bool) ?? true
            await camera.startRecording(forceBlackout: blackout)
            output = camera.statusSummaryJSON()
            succeeded = camera.isRecording

        case "stop_recording":
            camera.stopRecording()
            output = "Stop recording signal sent. \(camera.statusSummaryJSON())"

        case "list_recordings":
            camera.refreshRecordings()
            if camera.recordings.isEmpty {
                output = "No recordings found."
            } else {
                output = camera.recordings.map { item in
                    let mb = Double(item.sizeBytes) / (1024 * 1024)
                    return String(format: "%@ | %.1fs | %.2f MB", item.fileName, item.durationSeconds, mb)
                }.joined(separator: "\n")
            }

        default:
            if let plugin = pluginsProvider().first(where: { $0.name == name && $0.isEnabled }) {
                let res = await jsRuntime.executePlugin(plugin, argumentsJSON: argumentsJSON)
                if let err = res.error {
                    output = "Plugin '\(plugin.name)' error: \(err)"
                    succeeded = false
                } else {
                    output = res.output.isEmpty ? "(plugin returned empty)" : res.output
                }
            } else {
                output = "Unknown or disabled tool: \(name)"
                succeeded = false
            }
        }

        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        let clipped = AgentTurnPolicy.diagnostic(output, succeeded: succeeded, exitCode: exitCode)
        audit.log(.tool, "Tool \(name) (\(elapsed)ms)", isError: !succeeded)

        return ToolCallRecord(
            id: UUID().uuidString,
            name: name,
            argumentsJSON: argumentsJSON,
            output: clipped,
            succeeded: succeeded,
            durationMs: elapsed,
            diff: diff
        )
    }

    private func globToRegex(_ pattern: String) -> NSRegularExpression? {
        var rx = "^"
        for ch in pattern {
            switch ch {
            case "*": rx += ".*"
            case "?": rx += "."
            case ".", "+", "(", ")", "[", "]", "{", "}", "^", "$", "|", "\\":
                rx += "\\\(ch)"
            default:
                rx.append(ch)
            }
        }
        rx += "$"
        return try? NSRegularExpression(pattern: rx, options: [.caseInsensitive])
    }

    private func parseArgs(_ json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func performHTTP(url: URL, method: String, body: String?) async -> (output: String, succeeded: Bool) {
        guard ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"].contains(method),
              (body?.utf8.count ?? 0) <= 262_144 else {
            return ("Invalid method or body exceeds 256 KiB.", false)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        if let body = body, !body.isEmpty {
            request.httpBody = body.data(using: .utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await BoundedHTTP.load(request, limit: 262_144)
            let code = response.statusCode
            let text = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
            return ("HTTP \(code)\n\(text)", (200...299).contains(code))
        } catch {
            return ("HTTP Error: \(error.localizedDescription)", false)
        }
    }

    private func buildDeviceStatusJSON() -> String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let freeGB = Double(workspace.availableDiskBytes()) / 1_073_741_824.0
        let dict: [String: Any] = [
            "device_name": UIDevice.current.name,
            "system": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            "model": UIDevice.current.model,
            "python_embedded": pythonRuntime.isCompiledIn,
            "python_version": pythonRuntime.versionString,
            "pip_packages_count": pythonRuntime.pipList().count,
            "battery_percent": Int(max(0, UIDevice.current.batteryLevel) * 100),
            "disk_free_gb": String(format: "%.2f", freeGB),
            "workspace_files": workspace.listAllFilesRecursive().count,
            "recordings_count": camera.recordings.count
        ]
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{}"
    }
}
