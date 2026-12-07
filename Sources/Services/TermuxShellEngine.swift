import Foundation
import CryptoKit
import Combine
import UIKit

struct TerminalLine: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isCommand: Bool
    let isError: Bool
    let timestamp: Date

    init(_ text: String, isCommand: Bool = false, isError: Bool = false) {
        self.text = text
        self.isCommand = isCommand
        self.isError = isError
        self.timestamp = Date()
    }
}

enum InteractiveREPLMode: Equatable {
    case shell
    case codex
    case agy
}

struct CatalogPackage: Identifiable {
    enum Kind {
        case jsPlugin(JSToolPlugin)
        case agentProfile(AgentProfile)
        case pipBundle([String])
    }
    let id: String
    let name: String
    let category: String
    let summary: String
    let kind: Kind
}

@MainActor
final class TermuxShellEngine: ObservableObject {
    @Published private(set) var lines: [TerminalLine] = []
    @Published private(set) var currentDir: String = ""
    @Published private(set) var history: [String] = []
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var replMode: InteractiveREPLMode = .shell

    private var env: [String: String] = [
        "USER": "u0_astrix",
        "SHELL": "/bin/agentdeck-sh",
        "HOME": "~",
        "TERM": "xterm-256color",
        "PREFIX": "/data/agentdeck/usr",
        "PATH": "/bin:/usr/bin:~/.agentdeck/bin"
    ]
    private var aliases: [String: String] = [
        "ll": "ls -la",
        "py": "python3",
        "gemini": "agy"
    ]

    private var codexHistory: [ChatMessage] = []
    private var agyHistory: [ChatMessage] = []

    private weak var container: AppContainer?

    static let builtInCatalog: [CatalogPackage] = [
        CatalogPackage(
            id: "python-net-pack",
            name: "python-net-pack",
            category: "pip-bundle",
            summary: "Installs pure-Python HTTP/HTML/YAML libs (requests, beautifulsoup4, pyyaml) via PyPI",
            kind: .pipBundle(["requests", "beautifulsoup4", "pyyaml"])
        ),
        CatalogPackage(
            id: "python-rich-cli",
            name: "python-rich-cli",
            category: "pip-bundle",
            summary: "Installs rich + click + tabulate for building CLI apps in Python 3.13",
            kind: .pipBundle(["rich", "click", "tabulate"])
        ),
        CatalogPackage(
            id: "todo-cli",
            name: "todo-cli",
            category: "js-tool",
            summary: "Persistent task manager stored in workspace/todos.json",
            kind: .jsPlugin(JSToolPlugin(
                id: "pkg-todo-cli",
                name: "todo-cli",
                description: "Manage persistent todos (action: list|add|done|clear, text, index).",
                parameters: [
                    ToolParameterSpec(name: "action", type: "string", description: "list, add, done, or clear", required: true),
                    ToolParameterSpec(name: "text", type: "string", description: "Task text for add", required: false),
                    ToolParameterSpec(name: "index", type: "number", description: "1-based index for done", required: false)
                ],
                script: """
                function run(args, ctx) {
                  var raw = ctx.readFile("todos.json");
                  var list = [];
                  try { if (raw) list = JSON.parse(raw); } catch (e) { list = []; }
                  var act = (args.action || "list").toLowerCase();
                  if (act === "add" && args.text) {
                    list.push({ text: String(args.text), done: false, created: ctx.nowISO() });
                    ctx.writeFile("todos.json", JSON.stringify(list, null, 2));
                    return "Added todo #" + list.length + ": " + args.text;
                  }
                  if (act === "done" && args.index) {
                    var i = Number(args.index) - 1;
                    if (list[i]) {
                      list[i].done = true;
                      ctx.writeFile("todos.json", JSON.stringify(list, null, 2));
                      return "Completed #" + args.index;
                    }
                    return "Index out of range";
                  }
                  if (act === "clear") {
                    ctx.writeFile("todos.json", "[]");
                    return "Cleared all todos.";
                  }
                  if (list.length === 0) return "(no todos)";
                  return list.map(function(t, idx) {
                    return (idx + 1) + ". [" + (t.done ? "x" : " ") + "] " + t.text;
                  }).join("\\n");
                }
                """,
                isEnabled: true,
                version: "1.0.0"
            ))
        ),
        CatalogPackage(
            id: "http-bench",
            name: "http-bench",
            category: "js-tool",
            summary: "Quick HTTP response check & byte-size inspector",
            kind: .jsPlugin(JSToolPlugin(
                id: "pkg-http-bench",
                name: "http-bench",
                description: "Fetches a URL and reports payload size and preview.",
                parameters: [
                    ToolParameterSpec(name: "url", type: "string", description: "Target URL", required: true)
                ],
                script: """
                function run(args, ctx) {
                  var body = ctx.httpGet(args.url);
                  return JSON.stringify({
                    url: args.url,
                    bytes: body.length,
                    preview: body.slice(0, 220)
                  }, null, 2);
                }
                """,
                isEnabled: true,
                version: "1.0.0"
            ))
        ),
        CatalogPackage(
            id: "openclaw-agent",
            name: "openclaw-agent",
            category: "ai-agent",
            summary: "Autonomous Python + Shell multi-step AI agent profile",
            kind: .agentProfile(AgentProfile(
                id: "agent-openclaw",
                name: "OpenClaw Mobile",
                role: "Autonomous Shell & Python Operator",
                icon: "bolt.shield.fill",
                systemPrompt: """
                You are OpenClaw Mobile running inside AgentDeck on iOS 27.
                Use `run_python`, `pip_install`, `sh`, `read_file`, `write_file`, and `edit_file` to build, test, and verify everything cleanly.
                """,
                providerID: "openai",
                modelOverride: "",
                enabledTools: AgentProfile.fullDeveloperTools,
                temperature: 0.2,
                maxSteps: 14,
                isBuiltIn: false
            ))
        )
    ]

    @TaskLocal private static var agentCommand = false
    private var commandDirectory: String { Self.agentCommand ? "" : currentDir }

    @Published var streamingText = ""
    @Published var attachments: [ImageAttachment] = []

    init() {
        printBanner()
    }

    func attach(container: AppContainer) {
        self.container = container
        codexHistory = container.workspace.loadJSON([ChatMessage].self, fileName: "cli-codex.json") ?? []
        agyHistory = container.workspace.loadJSON([ChatMessage].self, fileName: "cli-agy.json") ?? []
    }

    func clearOutput() { lines.removeAll() }

    private static let commands = ["help", "clear", "codex", "agy", "gemini", "agent", "python3", "python", "pip", "pip3",
        "git", "node", "js", "pkg", "web", "web-pkg", "rec", "inspect", "cam", "curl", "remote", "pwd", "cd", "ls", "tree", "mkdir", "touch", "cat",
        "head", "tail", "wc", "grep", "sort", "uniq", "sed", "tr", "cut", "diff", "zip", "unzip", "find", "echo",
        "cp", "mv", "rm", "env", "export", "unset", "alias", "which", "history", "whoami", "uname", "date",
        "df", "sysinfo", "sha256", "base64", "json"]

    func completions(for input: String) -> [String] {
        guard let container else { return [] }
        let fragment = input.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        let token = input.last?.isWhitespace == true ? "" : fragment
        let prefix = String(input.dropLast(token.count))
        if prefix.trimmingCharacters(in: .whitespaces).isEmpty && !token.contains("/") {
            let names = Set(Self.commands + Array(aliases.keys) + container.plugins.filter(\.isEnabled).map(\.name))
            return names.filter { $0.hasPrefix(token) }.sorted().map { $0 + " " }
        }
        let boundary = token.lastIndex(of: "/").map { token.index(after: $0) } ?? token.startIndex
        let directory = String(token[..<boundary])
        let filename = String(token[boundary...])
        let files = (try? container.workspace.listFiles(in: directory.isEmpty ? currentDir : resolveRelativePath(directory))) ?? []
        return files.filter { $0.name.hasPrefix(filename) }.map { file in
            let candidate = directory + file.name + (file.isDirectory ? "/" : "")
            return prefix + (candidate.contains(where: { $0.isWhitespace || "'\"|;<>&$".contains($0) })
                ? ShellSyntax.quote(candidate) : candidate) + (file.isDirectory ? "" : " ")
        }
    }

    var promptPrefix: String {
        switch replMode {
        case .codex:
            return "codex>"
        case .agy:
            return "agy>"
        case .shell:
            let dir = currentDir.isEmpty ? "~" : "~/\(currentDir)"
            return "u0_astrix@ios:\(dir)$"
        }
    }

    func printBanner() {
        lines = [
            TerminalLine("AgentDeck v2.0 — Termux-Style Dev Environment (iOS 27)"),
            TerminalLine("Runtimes: CPython 3.13 + pip (PyPI) | JavaScriptCore (node/js) | POSIX Pipes + git"),
            TerminalLine("AI CLIs:  codex (ChatGPT/OpenAI)  |  agy / gemini (Google Gemini Native)"),
            TerminalLine("Quick start: 'help' | 'python3 --version' | 'codex --help' | 'agy --help'"),
            TerminalLine("")
        ]
    }

    func appendLine(_ text: String, isCommand: Bool = false, isError: Bool = false) {
        lines.append(TerminalLine(text, isCommand: isCommand, isError: isError))
        if lines.count > 800 {
            lines = Array(lines.suffix(650))
        }
    }

    @discardableResult
    func runCommandLine(_ rawInput: String, echoToTerminal: Bool = true, ignoreREPL: Bool = false) async -> String {
        guard !isBusy else { return "Terminal is busy." }
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return "" }
        let sensitive = Set(["login", "set-key", "export"])
        let privateInput = (try? ShellSyntax.tokenize(input))?.contains { token in
            if case .word(let word) = token { return sensitive.contains(word.lowercased()) }
            return false
        } ?? true
        if echoToTerminal {
            appendLine(privateInput ? "[credential command]" : input, isCommand: true)
            if !privateInput, history.last != input {
                history.append(input)
                if history.count > 150 { history.removeFirst() }
            }
        }
        isBusy = true
        defer { isBusy = false; streamingText = "" }

        let result: (String, Bool)
        if !ignoreREPL, replMode != .shell, let container {
            let cli = replMode == .codex ? "codex" : "agy"
            if ["/exit", "exit", "quit"].contains(input) {
                replMode = .shell
                result = ("Exited \(cli).", true)
            } else if input == "/reset" || input == "/resume" {
                result = await runDedicatedCodingCLI(cliName: cli, args: [String(input.dropFirst())], container: container)
            } else {
                result = await runDedicatedCodingCLI(cliName: cli, args: ["run", input], container: container)
            }
        } else {
            result = await executeShell(input, agentOrigin: false)
        }
        if echoToTerminal && !result.0.isEmpty { appendLine(result.0, isError: !result.1) }
        return result.0
    }

    func runAgentCommand(_ source: String) async -> (String, Bool) {
        await Self.$agentCommand.withValue(true) {
            await executeShell(source, agentOrigin: true)
        }
    }

    private func executeShell(_ source: String, agentOrigin: Bool) async -> (String, Bool) {
        guard let container else { return ("Shell unavailable.", false) }
        do {
            let document = try ShellSyntax.heredoc(source)
            var lookup = agentOrigin ? [:] : env
            lookup["PWD"] = commandDirectory.isEmpty ? "/Workspace" : "/Workspace/\(commandDirectory)"
            let tokens = try ShellSyntax.tokenize(document?.header ?? source, environment: lookup)
            var pipeline: [[ShellSyntax.Token]] = [[]]
            var outputs: [String] = []
            var success = true
            var condition = ";"
            for token in tokens + [.operation(";")] {
                try Task.checkCancellation()
                switch token {
                case .operation("|"):
                    pipeline.append([])
                case .operation(let op) where [";", "&&", "||"].contains(op):
                    if pipeline.contains(where: { !$0.isEmpty }),
                       condition == ";" || (condition == "&&" && success) || (condition == "||" && !success) {
                        let result = try await executePipeline(pipeline, input: document?.input, container: container, agentOrigin: agentOrigin)
                        if !result.0.isEmpty { outputs.append(result.0) }
                        success = result.1
                    }
                    condition = op
                    pipeline = [[]]
                default:
                    pipeline[pipeline.count - 1].append(token)
                }
            }
            return (outputs.joined(separator: "\n"), success)
        } catch {
            return (Task.isCancelled ? "Interrupted" : "sh: \(error.localizedDescription)", false)
        }
    }

    private func executePipeline(_ pipeline: [[ShellSyntax.Token]], input: String?, container: AppContainer, agentOrigin: Bool) async throws -> (String, Bool) {
        var input = input
        var output = ("", true)
        for stage in pipeline {
            try Task.checkCancellation()
            var words: [String] = []
            var destination: (path: String, append: Bool)?
            var index = 0
            while index < stage.count {
                switch stage[index] {
                case .word(let text):
                    words.append(text)
                    index += 1
                case .operation(let op):
                    guard ["<", ">", ">>"].contains(op), index + 1 < stage.count,
                          case .word(let path) = stage[index + 1] else {
                        throw ShellSyntax.ParseError(message: "Invalid redirection.")
                    }
                    let relative = resolveRelativePath(path)
                    if op == "<" { input = try container.workspace.readFile(relative) }
                    else { destination = (relative, op == ">>") }
                    index += 2
                }
            }
            guard let first = words.first else { throw ShellSyntax.ParseError(message: "Expected a command.") }
            if !agentOrigin, let expansion = aliases[first] {
                let aliasTokens = try ShellSyntax.tokenize(expansion, environment: env)
                let expanded = aliasTokens.compactMap { token -> String? in
                    if case .word(let word) = token { return word }
                    return nil
                }
                guard expanded.count == aliasTokens.count, !expanded.isEmpty else {
                    throw ShellSyntax.ParseError(message: "Aliases take a command and arguments.")
                }
                words = expanded + words.dropFirst()
            }
            let command = words[0]
            let args = Array(words.dropFirst())
            if agentOrigin && (["remote", "agent", "codex", "agy", "gemini", "cam", "termux-camera",
                "env", "export", "unset", "alias", "history", "cd", "clear", "curl", "pkg"].contains(command)
                || !Self.commands.contains(command)) {
                return ("Use the dedicated agent tool or the interactive Terminal for \(command).", false)
            }
            output = await dispatch(command: command, args: args, stdin: input, container: container)
            try Task.checkCancellation()
            if let destination, output.1 {
                let current: String
                let url = try container.workspace.resolveWorkspacePath(destination.path)
                if destination.append && FileManager.default.fileExists(atPath: url.path) {
                    current = try container.workspace.readFile(destination.path)
                } else {
                    current = ""
                }
                try container.workspace.writeFile(destination.path, content: current + output.0)
                output = ("", true)
            }
            input = output.1 ? output.0 : nil
            if !output.1 { break }
        }
        return output
    }

    // MARK: - Command Dispatcher

    private func dispatch(command: String, args: [String], stdin: String?, container: AppContainer) async -> (output: String, succeeded: Bool) {
        let ws = container.workspace
        let env = Self.agentCommand ? [:] : self.env

        switch command {
        case "help":
            return ("""
            AgentDeck v2 — Full Termux-Style CLI Reference:
              AI CLIs:
                codex [prompt]             ChatGPT/OpenAI coding agent (empty = interactive REPL)
                codex login <sk-...>       Save OpenAI API key in Keychain
                codex model <name>         Set Codex model (e.g. gpt-4.1, o4-mini)
                agy [prompt]               Google Gemini native coding agent (alias: gemini)
                agy login <AIza...>        Save Gemini API key in Keychain
                agy model <name>           Set Gemini model (e.g. gemini-2.5-pro, gemini-2.5-flash)
                agent [list|use|run|...]   Switch or run any installed AI agent
              Python & Packages:
                python3 [-V|-c code|-m mod|file.py]   Embedded native CPython 3.13
                pip install -r requirements.txt         Install pure-Python PyPI wheels
                pip list | show | uninstall | freeze    Manage installed packages
                pkg [search|list|install|install-url|remove]   Termux-style package manager
                node / js [-e code|-f file.js|file.js]         JavaScriptCore ES6 runtime
              Files, Pipes & VCS:
                pwd, cd, ls [-la], tree, mkdir, touch, cat, head, tail, wc, grep, find
                sed 's/a/b/g', sort, uniq, cut, tr, diff, cp, mv, rm, zip, unzip
                git [init|status|add|commit -m|log|diff|checkout]
              Net, Crypto & System:
                curl [-X METHOD] [-H 'K:V'] [-d BODY] <url>, json, sha256, base64 [-d]
                remote <command> [args]            Run an action on the configured HTTPS host
                env, export K=V, unset K, alias, which, whoami, uname, date, df, sysinfo, clear
              Web, Audio & Binary Tools:
                web [new [dir]|serve [dir] [port]|stop|status]   Local HTTP server & HTML/CSS/JS studio
                web-pkg install <pkg> [dir]                      Download offline JS/CSS libs from jsDelivr
                rec [start|stop|list]                            Background lock-screen audio recorder
                inspect <file>                                   Mach-O, SHA-256, Plist, SQLite inspector
              Hardware:
                cam [status|rec --blackout|stop|list]
            """, true)

        case "clear":
            lines.removeAll()
            return ("", true)

        case "codex":
            return await runDedicatedCodingCLI(cliName: "codex", args: args, container: container)

        case "agy", "gemini":
            return await runDedicatedCodingCLI(cliName: "agy", args: args, container: container)

        case "python3", "python":
            return await runPythonCLI(args: args, stdin: stdin, container: container)

        case "pip", "pip3":
            return await runPipCLI(args: args, container: container)

        case "git":
            return container.gitService.run(args: args)

        case "node", "js":
            return await runNodeJSCLI(args: args, container: container)

        case "pwd":
            return (commandDirectory.isEmpty ? "/Workspace" : "/Workspace/\(commandDirectory)", true)

        case "cd":
            let target = args.first ?? ""
            if target.isEmpty || target == "~" || target == "/" {
                currentDir = ""
                return ("", true)
            }
            let nextRel = resolveRelativePath(target)
            do {
                let url = try ws.resolveWorkspacePath(nextRel)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                    return ("cd: no such directory: \(target)", false)
                }
                currentDir = nextRel
                return ("", true)
            } catch {
                return ("cd: \(error.localizedDescription)", false)
            }

        case "ls":
            let flags = args.filter { $0.hasPrefix("-") }.joined()
            let pathArg = args.first { !$0.hasPrefix("-") } ?? ""
            let targetRel = pathArg.isEmpty ? commandDirectory : resolveRelativePath(pathArg)
            do {
                let items = try ws.listFiles(in: targetRel)
                if items.isEmpty { return ("(empty)", true) }
                if flags.contains("l") {
                    let df = DateFormatter()
                    df.dateFormat = "MM-dd HH:mm"
                    let formatted = items.map { item in
                        let perm = item.isDirectory ? "drwxr-xr-x" : "-rw-r--r--"
                        let sizeStr = String(format: "%8lld", item.sizeBytes)
                        let name = item.isDirectory ? "\(item.name)/" : item.name
                        return "\(perm) \(sizeStr) \(df.string(from: item.modifiedAt)) \(name)"
                    }.joined(separator: "\n")
                    return (formatted, true)
                } else {
                    return (items.map { $0.isDirectory ? "\($0.name)/" : $0.name }.joined(separator: "\n"), true)
                }
            } catch {
                return ("ls: \(error.localizedDescription)", false)
            }

        case "tree":
            let all = ws.listAllFilesRecursive()
            if all.isEmpty { return ("(empty workspace)", true) }
            return (all.map { $0.isDirectory ? "├── \($0.relativePath)/" : "├── \($0.relativePath) (\($0.sizeBytes) B)" }.joined(separator: "\n"), true)

        case "mkdir":
            guard let target = args.last, !target.hasPrefix("-") else { return ("usage: mkdir [-p] <dir>", false) }
            do {
                let url = try ws.resolveWorkspacePath(resolveRelativePath(target))
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                return ("", true)
            } catch {
                return ("mkdir: \(error.localizedDescription)", false)
            }

        case "touch":
            guard let target = args.first else { return ("usage: touch <file>", false) }
            let rel = resolveRelativePath(target)
            do {
                let url = try ws.resolveWorkspacePath(rel)
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
                } else {
                    try ws.createFile(rel, content: "")
                }
                return ("", true)
            } catch {
                return ("touch: \(error.localizedDescription)", false)
            }

        case "cat":
            if args.isEmpty, let piped = stdin { return (piped, true) }
            guard !args.isEmpty else { return ("usage: cat <file...>", false) }
            var out: [String] = []
            for p in args {
                do {
                    out.append(try ws.readFile(resolveRelativePath(p)))
                } catch {
                    return ("cat: \(p): \(error.localizedDescription)", false)
                }
            }
            return (out.joined(separator: "\n"), true)

        case "head", "tail":
            var count = 10
            var fileArg: String?
            var i = 0
            while i < args.count {
                if args[i] == "-n", i + 1 < args.count, let n = Int(args[i + 1]) {
                    count = max(1, n); i += 2
                } else {
                    fileArg = args[i]; i += 1
                }
            }
            let text: String
            if let f = fileArg {
                guard let loaded = try? ws.readFile(resolveRelativePath(f)) else {
                    return ("\(command): cannot read \(f)", false)
                }
                text = loaded
            } else if let piped = stdin {
                text = piped
            } else {
                return ("usage: \(command) [-n N] <file>", false)
            }
            let arr = text.components(separatedBy: .newlines)
            let slice = (command == "head") ? Array(arr.prefix(count)) : Array(arr.suffix(count))
            return (slice.joined(separator: "\n"), true)

        case "wc":
            let flag = args.first(where: { $0.hasPrefix("-") }) ?? ""
            let fileArg = args.first(where: { !$0.hasPrefix("-") })
            let text: String
            if let f = fileArg {
                guard let loaded = try? ws.readFile(resolveRelativePath(f)) else { return ("wc: cannot read \(f)", false) }
                text = loaded
            } else if let piped = stdin {
                text = piped
            } else {
                return ("usage: wc [-l|-w|-c] <file>", false)
            }
            let linesCount = text.isEmpty ? 0 : text.components(separatedBy: .newlines).count
            let wordsCount = text.split { $0.isWhitespace }.count
            let bytesCount = text.utf8.count
            if flag == "-l" { return ("\(linesCount)", true) }
            if flag == "-w" { return ("\(wordsCount)", true) }
            if flag == "-c" { return ("\(bytesCount)", true) }
            return ("  \(linesCount)  \(wordsCount)  \(bytesCount) \(fileArg ?? "")", true)

        case "grep":
            let invert = args.contains("-v")
            let positional = args.filter { !$0.hasPrefix("-") }
            guard let pattern = positional.first else { return ("usage: grep [-v] <pattern> [file]", false) }
            let sourceText: String
            if positional.count >= 2 {
                guard let loaded = try? ws.readFile(resolveRelativePath(positional[1])) else {
                    return ("grep: cannot read \(positional[1])", false)
                }
                sourceText = loaded
            } else if let piped = stdin {
                sourceText = piped
            } else {
                return ("usage: grep <pattern> <file>", false)
            }
            let matches = sourceText.components(separatedBy: .newlines).enumerated().compactMap { idx, line -> String? in
                let hit = line.localizedCaseInsensitiveContains(pattern)
                if hit != invert {
                    return positional.count >= 2 ? "\(idx + 1): \(line)" : line
                }
                return nil
            }
            return (matches.joined(separator: "\n"), true)

        case "sort":
            let rev = args.contains("-r")
            let fileArg = args.first(where: { !$0.hasPrefix("-") })
            let text = (fileArg != nil ? (try? ws.readFile(resolveRelativePath(fileArg!))) : stdin) ?? ""
            let sorted = text.components(separatedBy: .newlines).sorted { rev ? $0 > $1 : $0 < $1 }
            return (sorted.joined(separator: "\n"), true)

        case "uniq":
            let fileArg = args.first(where: { !$0.hasPrefix("-") })
            let text = (fileArg != nil ? (try? ws.readFile(resolveRelativePath(fileArg!))) : stdin) ?? ""
            var out: [String] = []
            for line in text.components(separatedBy: .newlines) {
                if out.last != line { out.append(line) }
            }
            return (out.joined(separator: "\n"), true)

        case "sed":
            guard let expr = args.first else { return ("usage: sed 's/old/new/g' [file]", false) }
            let parts = expr.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 && parts[0] == "s" else {
                return ("sed: only substitution s/old/new/[g] supported", false)
            }
            let oldStr = parts[1]
            let newStr = parts[2]
            let text: String
            if args.count >= 2 {
                guard let loaded = try? ws.readFile(resolveRelativePath(args[1])) else { return ("sed: cannot read \(args[1])", false) }
                text = loaded
            } else if let piped = stdin {
                text = piped
            } else {
                return ("usage: sed 's/old/new/g' <file>", false)
            }
            return (text.replacingOccurrences(of: oldStr, with: newStr), true)

        case "tr":
            guard args.count >= 2, let piped = stdin else { return ("usage: <cmd> | tr <from> <to>", false) }
            return (piped.replacingOccurrences(of: args[0], with: args[1]), true)

        case "cut":
            var delim = " "
            var field = 1
            var i = 0
            while i < args.count {
                if args[i] == "-d", i + 1 < args.count { delim = args[i + 1]; i += 2 }
                else if args[i] == "-f", i + 1 < args.count, let f = Int(args[i + 1]) { field = max(1, f); i += 2 }
                else { i += 1 }
            }
            guard let piped = stdin else { return ("usage: <cmd> | cut -d <delim> -f <N>", false) }
            let out = piped.components(separatedBy: .newlines).map { line -> String in
                let cols = line.components(separatedBy: delim)
                return field - 1 < cols.count ? cols[field - 1] : ""
            }
            return (out.joined(separator: "\n"), true)

        case "diff":
            guard args.count >= 2 else { return ("usage: diff <file1> <file2>", false) }
            guard let t1 = try? ws.readFile(resolveRelativePath(args[0])),
                  let t2 = try? ws.readFile(resolveRelativePath(args[1])) else {
                return ("diff: cannot read input files", false)
            }
            if t1 == t2 { return ("(files identical)", true) }
            return (LocalGitService.simpleUnifiedDiff(oldName: args[0], newName: args[1], oldText: t1, newText: t2), true)

        case "zip":
            guard args.count >= 2 else { return ("usage: zip <archive.zip> <file_or_dir>", false) }
            guard let outZip = try? ws.resolveWorkspacePath(resolveRelativePath(args[0])).path,
                  let target = try? ws.resolveWorkspacePath(resolveRelativePath(args[1])).path,
                  !outZip.hasPrefix(target + "/"), outZip != target else { return ("zip: invalid paths", false) }
            let code = """
            import zipfile, os, sys
            out_zip, src = sys.argv[1], sys.argv[2]
            with zipfile.ZipFile(out_zip, 'w', zipfile.ZIP_DEFLATED) as zf:
                if os.path.isdir(src):
                    for r, _, files in os.walk(src):
                        for fn in files:
                            full = os.path.join(r, fn)
                            if os.path.islink(full):
                                continue
                            zf.write(full, os.path.relpath(full, os.path.dirname(src)))
                else:
                    zf.write(src, os.path.basename(src))
            print("Created", out_zip)
            """
            let wd = (try? ws.resolveWorkspacePath(commandDirectory)) ?? ws.filesRootURL
            let res = await container.pythonRuntime.runCode(code, workingDir: wd, argv: ["zip", outZip, target], env: env)
            return (res.combinedOutput, res.exitCode == 0)

        case "unzip":
            guard let srcZip = args.first else { return ("usage: unzip <archive.zip> [dest_dir]", false) }
            let destination = args.count >= 2 ? resolveRelativePath(args[1]) : commandDirectory
            guard let dest = try? ws.resolveWorkspacePath(destination).path,
                  let archive = try? ws.resolveWorkspacePath(resolveRelativePath(srcZip)).path else { return ("unzip: invalid paths", false) }
            let code = """
            from pathlib import Path
            import zipfile, sys
            root = Path(sys.argv[2]).resolve()
            with zipfile.ZipFile(sys.argv[1]) as zf:
                entries = zf.infolist()
                if len(entries) > 10000 or sum(entry.file_size for entry in entries) > 100 * 1024 * 1024:
                    raise ValueError("Archive exceeds extraction limits")
                for entry in entries:
                    relative = Path(entry.filename)
                    if relative.is_absolute() or ".." in relative.parts or not (root / relative).resolve().is_relative_to(root):
                        raise ValueError("Archive entry escapes destination")
                zf.extractall(root)
                print("Extracted", len(entries), "entries")
            """
            let wd = (try? ws.resolveWorkspacePath(commandDirectory)) ?? ws.filesRootURL
            let res = await container.pythonRuntime.runCode(code, workingDir: wd, argv: ["unzip", archive, dest], env: env)
            return (res.combinedOutput, res.exitCode == 0)

        case "find":
            let needle = args.first ?? ""
            let all = ws.listAllFilesRecursive()
            let filtered = (needle.isEmpty || needle == ".") ? all : all.filter { $0.relativePath.localizedCaseInsensitiveContains(needle) }
            return (filtered.map { $0.relativePath }.joined(separator: "\n"), true)

        case "echo":
            return (args.joined(separator: " ") + "\n", true)

        case "cp", "mv":
            guard args.count >= 2 else { return ("usage: \(command) <src> <dst>", false) }
            do {
                let srcURL = try ws.resolveWorkspacePath(resolveRelativePath(args[0]))
                let dstURL = try ws.resolveWorkspacePath(resolveRelativePath(args[1]))
                guard srcURL != dstURL, srcURL != ws.filesRootURL, dstURL != ws.filesRootURL,
                      !dstURL.path.hasPrefix(srcURL.path + "/") else { return ("Invalid source or destination.", false) }
                let manager = FileManager.default
                if manager.fileExists(atPath: dstURL.path) {
                    let source = try srcURL.resourceValues(forKeys: [.isRegularFileKey])
                    let destination = try dstURL.resourceValues(forKeys: [.isRegularFileKey])
                    guard source.isRegularFile == true, destination.isRegularFile == true else {
                        return ("A directory or special file already exists at the destination.", false)
                    }
                    if command == "cp" {
                        try Data(contentsOf: srcURL).write(to: dstURL, options: .atomic)
                    } else {
                        _ = try manager.replaceItemAt(dstURL, withItemAt: srcURL)
                    }
                } else if command == "cp" {
                    try manager.copyItem(at: srcURL, to: dstURL)
                } else {
                    try manager.moveItem(at: srcURL, to: dstURL)
                }
                return ("", true)
            } catch {
                return ("\(command): \(error.localizedDescription)", false)
            }

        case "rm":
            let targets = args.filter { !$0.hasPrefix("-") }
            guard !targets.isEmpty else { return ("usage: rm [-rf] <path>", false) }
            for t in targets {
                do { try ws.deleteFile(resolveRelativePath(t)) }
                catch { return ("rm: \(t): \(error.localizedDescription)", false) }
            }
            return ("", true)

        case "env":
            return (env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n"), true)

        case "export":
            guard let pair = args.first, let eq = pair.firstIndex(of: "=") else { return ("usage: export KEY=VALUE", false) }
            self.env[String(pair[..<eq])] = String(pair[pair.index(after: eq)...])
            return ("", true)

        case "unset":
            guard let key = args.first else { return ("usage: unset KEY", false) }
            self.env.removeValue(forKey: key)
            return ("", true)

        case "alias":
            if args.isEmpty {
                return (aliases.sorted { $0.key < $1.key }.map { "alias \($0.key)='\($0.value)'" }.joined(separator: "\n"), true)
            }
            let joined = args.joined(separator: " ")
            if let eq = joined.firstIndex(of: "=") {
                let k = String(joined[..<eq]).trimmingCharacters(in: .whitespaces)
                let v = String(joined[joined.index(after: eq)...]).trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
                aliases[k] = v
                return ("alias \(k)='\(v)'", true)
            }
            return ("usage: alias name='command'", false)

        case "which":
            guard let target = args.first else { return ("usage: which <command>", false) }
            let builtins = ["codex","agy","gemini","python3","python","pip","pip3","node","js","git","pkg","web","web-pkg","rec","inspect","agent","cam","remote","curl","ls","cd","cat","grep","sed","diff","zip","unzip","sh"]
            if builtins.contains(target) { return ("/data/agentdeck/usr/bin/\(target)", true) }
            if container.plugins.contains(where: { $0.name == target && $0.isEnabled }) {
                return ("~/.agentdeck/plugins/\(target).js", true)
            }
            if let al = aliases[target] { return ("\(target): aliased to \(al)", true) }
            return ("\(target) not found", false)

        case "history":
            return (history.enumerated().map { "\($0.offset + 1)  \($0.element)" }.joined(separator: "\n"), true)

        case "whoami":
            return (env["USER"] ?? "u0_astrix", true)

        case "uname":
            return ("Darwin iPhone-AgentDeck \(UIDevice.current.systemVersion) arm64 iOS-Sandbox", true)

        case "date":
            return (ISO8601DateFormatter().string(from: Date()), true)

        case "df":
            let freeGB = Double(ws.availableDiskBytes()) / 1_073_741_824.0
            return (String(format: "Filesystem       Available   Mounted on\n/var/mobile      %.2f GiB   /Workspace", freeGB), true)

        case "sysinfo", "termux-info":
            UIDevice.current.isBatteryMonitoringEnabled = true
            let battery = Int(max(0, UIDevice.current.batteryLevel) * 100)
            let freeGB = Double(ws.availableDiskBytes()) / 1_073_741_824.0
            let pyStatus = container.pythonRuntime.isCompiledIn ? container.pythonRuntime.versionString : "Not linked (build via GitHub Actions)"
            return ("""
            AgentDeck Version: 2.0.0 (Termux-Style iOS 27 Dev Environment)
            OS: \(UIDevice.current.systemName) \(UIDevice.current.systemVersion) (\(UIDevice.current.model))
            Python Runtime: \(pyStatus)
            pip Packages: \(container.pythonRuntime.pipList().count) installed
            AI Coding CLIs: codex (OpenAI) | agy / gemini (Google Gemini Native)
            Battery: \(battery)% | Free Disk: \(String(format: "%.2f GB", freeGB))
            Installed Agents: \(container.agents.count) | JS Plugins: \(container.plugins.count)
            Recordings Vault: \(container.camera.recordings.count) file(s)
            """, true)

        case "sha256":
            let raw = args.isEmpty ? (stdin ?? "") : args.joined(separator: " ")
            let data: Data
            if args.count == 1, let fileText = try? ws.readFile(resolveRelativePath(args[0])) {
                data = Data(fileText.utf8)
            } else {
                data = Data(raw.utf8)
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return (digest, true)

        case "base64":
            if args.first == "-d" {
                let raw = args.count > 1 ? args.dropFirst().joined(separator: " ") : (stdin ?? "")
                guard let decoded = Data(base64Encoded: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                      let text = String(data: decoded, encoding: .utf8) else {
                    return ("base64: invalid base64 input", false)
                }
                return (text, true)
            } else {
                let raw = args.isEmpty ? (stdin ?? "") : args.joined(separator: " ")
                return (Data(raw.utf8).base64EncodedString(), true)
            }

        case "json":
            let text: String
            if let f = args.first {
                guard let loaded = try? ws.readFile(resolveRelativePath(f)) else { return ("json: cannot read \(f)", false) }
                text = loaded
            } else if let piped = stdin {
                text = piped
            } else {
                return ("usage: json <file> | <cmd> | json", false)
            }
            do {
                let obj = try JSONSerialization.jsonObject(with: Data(text.utf8))
                let pretty = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
                return (String(data: pretty, encoding: .utf8) ?? text, true)
            } catch {
                return ("json: \(error.localizedDescription)", false)
            }

        case "remote":
            return await RemoteHostBridge.run(arguments: args)

        case "curl":
            return await runCurl(args: args)

        case "pkg":
            return await runPkg(args: args, container: container)

        case "agent":
            return await runAgentCLI(args: args, container: container)

        case "cam", "termux-camera":
            return await runCamCLI(args: args, container: container)

        case "web":
            return await runWebCLI(args: args, container: container)

        case "web-pkg":
            return await runWebPkgCLI(args: args, container: container)

        case "rec":
            return await runAudioCLI(args: args, container: container)

        case "inspect":
            return runInspectCLI(args: args, container: container)

        default:
            if let plugin = container.plugins.first(where: { $0.name == command && $0.isEnabled }) {
                let argStr = args.joined(separator: " ")
                let jsonArgs = argStr.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
                    ? argStr
                    : "{\"input\":\"\(argStr.replacingOccurrences(of: "\"", with: "\\\""))\"}"
                let res = await container.jsRuntime.executePlugin(plugin, argumentsJSON: jsonArgs, environment: env)
                if let err = res.error { return ("\(command): \(err)", false) }
                return (formatJSOutput(res), true)
            }
            return ("sh: command not found: \(command). Run 'help' or 'pkg search'.", false)
        }
    }

    // MARK: - First-Class `codex` (ChatGPT) & `agy` (Gemini) CLIs

    private func runDedicatedCodingCLI(cliName: String, args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        let isCodex = (cliName == "codex")
        let agentID = isCodex ? "codex" : "agy"
        let providerID = isCodex ? "openai" : "gemini"
        let brand = isCodex ? "Codex (ChatGPT / OpenAI)" : "AGY (Antigravity / Google Gemini)"

        guard let agent = container.agent(withID: agentID) else {
            return ("\(cliName): built-in agent profile '\(agentID)' missing.", false)
        }
        guard var provider = container.providers.first(where: { $0.id == providerID }) else {
            return ("\(cliName): provider '\(providerID)' missing.", false)
        }

        // Empty args => enter interactive REPL mode!
        if args.isEmpty && attachments.isEmpty {
            replMode = isCodex ? .codex : .agy
            let hasKey = !KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
            return ("""
            Entered \(brand) interactive CLI [model: \(provider.defaultModel) | key: \(hasKey ? "OK" : "MISSING")]
            Tools enabled: python3, pip, sh (pipes/git), read/write/edit_file, glob, grep, http, js, cam
            Type your coding task, '/reset' to clear history, or '/exit' to return to shell.
            """, true)
        }

        switch args.first ?? "" {
        case "--help", "-h", "help":
            return ("""
            \(brand) CLI
            Usage:
              \(cliName)                         Enter interactive REPL (\(cliName)> prompt)
              \(cliName) "<prompt>"              Run autonomous coding agent with full tools
              \(cliName) --model <m> "<prompt>"  Run with a specific model override
              \(cliName) --steps <N> "<prompt>"  Override max tool-calling steps
              \(cliName) login <API_KEY>         Save API key securely in iOS Keychain
              \(cliName) model <model_name>      Set default model
              \(cliName) base-url <url>          Set custom API base URL
              \(cliName) status                  Show config, key status, and session length
              \(cliName) resume                  Resume the saved tool turn
              \(cliName) reset                   Clear persistent \(cliName) conversation history
            """, true)

        case "login":
            guard args.count >= 2 else { return ("usage: \(cliName) login <API_KEY>", false) }
            guard KeychainStore.shared.save(args[1], for: provider.apiKeyKeychainID) else { return ("Keychain save failed.", false) }
            return ("Saved \(brand) API key securely in iOS Keychain.", true)

        case "model":
            guard args.count >= 2 else { return ("Current \(cliName) model: \(provider.defaultModel)", true) }
            provider.defaultModel = args[1]
            container.updateProvider(provider)
            return ("Set \(cliName) default model -> \(provider.defaultModel)", true)

        case "base-url":
            guard args.count >= 2 else { return ("Current base URL: \(provider.baseURL)", true) }
            provider.baseURL = args[1]
            container.updateProvider(provider)
            return ("Set \(cliName) base URL -> \(provider.baseURL)", true)

        case "status":
            let hasKey = !KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
            let histCount = isCodex ? codexHistory.count : agyHistory.count
            return ("""
            CLI: \(brand)
            Provider: \(provider.name) (\(provider.kind.displayName))
            Endpoint: \(provider.baseURL)
            Model: \(provider.defaultModel)
            API Key: \(hasKey ? "Configured in Keychain" : "NOT SET — run `\(cliName) login <KEY>`")
            Enabled Tools: \(agent.enabledTools.count) native + \(container.plugins.filter(\.isEnabled).count) JS plugins
            Thread Messages: \(histCount)
            """, true)

        case "reset":
            if isCodex { codexHistory.removeAll() } else { agyHistory.removeAll() }
            container.workspace.saveJSON([ChatMessage](), fileName: "cli-\(cliName).json")
            container.workspace.removeCheckpoint(named: "turn-cli-\(cliName).json")
            return ("Cleared \(cliName) conversation thread.", true)

        default:
            break
        }

        // Parse optional flags --model / --steps before prompt
        var modelOverride: String?
        var maxStepsOverride: Int?
        var promptParts: [String] = []
        var i = 0
        while i < args.count {
            if (args[i] == "--model" || args[i] == "-m"), i + 1 < args.count {
                modelOverride = args[i + 1]; i += 2
            } else if args[i] == "--steps", i + 1 < args.count, let n = Int(args[i + 1]) {
                maxStepsOverride = n; i += 2
            } else if args[i] == "run" && i == 0 {
                i += 1
            } else {
                promptParts.append(args[i]); i += 1
            }
        }

        let prompt = promptParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty || !attachments.isEmpty else { return ("usage: \(cliName) \"<prompt>\"", false) }

        let historySnapshot = isCodex ? codexHistory : agyHistory
        let resuming = args == ["resume"]
        let filename = "turn-cli-\(cliName).json"
        let checkpoint = container.workspace.loadJSON(AgentCheckpoint.self, fileName: filename)
        if !resuming && checkpoint != nil { return ("A turn is saved. Use \(cliName) resume or reset.", false) }
        guard !resuming || checkpoint != nil else { return ("No saved turn to resume.", false) }
        var user = checkpoint?.user ?? ChatMessage(role: .user, content: prompt)
        if !resuming { user.attachments = attachments; attachments.removeAll() }
        let result = await container.agentRuntime.runTurn(
            agent: agent, provider: provider, history: historySnapshot, userPrompt: user.content,
            modelOverride: modelOverride, maxStepsOverride: maxStepsOverride, attachments: user.attachments ?? [],
            checkpointID: "cli-\(cliName)", userID: user.id, resume: resuming,
            onStream: { [weak self] text in self?.streamingText = text },
            onStatus: { [weak self] status in self?.appendLine("  [\(cliName)] \(status)") }
        )
        streamingText = ""
        if result.complete {
            let updated = historySnapshot.contains(where: { $0.id == user.id })
                ? historySnapshot : historySnapshot + [user, result.assistantMessage]
            if container.workspace.saveJSON(updated, fileName: "cli-\(cliName).json") {
                if isCodex { codexHistory = updated } else { agyHistory = updated }
                container.workspace.removeCheckpoint(named: filename)
            }
        }

        var blocks: [String] = []
        for tc in result.toolRecords {
            blocks.append("[\(tc.succeeded ? "OK" : "ERR") \(tc.name) \(tc.durationMs)ms] \(tc.output.prefix(500))")
        }
        blocks.append("[\(cliName)] \(result.assistantMessage.content)")
        return (blocks.joined(separator: "\n\n"), result.complete)
    }

    // MARK: - Python 3.13 & pip CLIs

    private func runPythonCLI(args: [String], stdin: String?, container: AppContainer) async -> (output: String, succeeded: Bool) {
        let wd = (try? container.workspace.resolveWorkspacePath(commandDirectory)) ?? container.workspace.filesRootURL
        let env = Self.agentCommand ? [:] : self.env

        if let stdin, args.isEmpty || args.first == "-" {
            let result = await container.pythonRuntime.runCode(stdin, workingDir: wd, argv: ["-"] + Array(args.dropFirst()), env: env)
            return (result.combinedOutput, result.exitCode == 0)
        }
        if args.isEmpty || args[0] == "-V" || args[0] == "--version" {
            let ver = container.pythonRuntime.versionString
            return ("Python \(ver)", container.pythonRuntime.isCompiledIn)
        }
        if args[0] == "-c" {
            let code = args.dropFirst().first ?? ""
            guard !code.isEmpty else { return ("usage: python3 -c \"<code>\"", false) }
            let res = await container.pythonRuntime.runCode(code, workingDir: wd, argv: ["-c"] + Array(args.dropFirst(2)), env: env, stdin: stdin)
            return (res.combinedOutput, res.exitCode == 0)
        }
        if args[0] == "-m", args.count >= 2 {
            let mod = args[1]
            let modArgs = Array(args.dropFirst(2))
            let res = await container.pythonRuntime.runModule(mod, args: modArgs, workingDir: wd, env: env, stdin: stdin)
            return (res.combinedOutput, res.exitCode == 0)
        }

        let relPath = resolveRelativePath(args[0])
        do {
            let scriptURL = try container.workspace.resolveWorkspacePath(relPath)
            guard FileManager.default.fileExists(atPath: scriptURL.path) else {
                return ("python3: can't open file '\(args[0])': No such file", false)
            }
            let res = await container.pythonRuntime.runScriptFile(scriptURL, workingDir: wd, argv: args, env: env, stdin: stdin)
            return (res.combinedOutput, res.exitCode == 0)
        } catch {
            return ("python3: \(error.localizedDescription)", false)
        }
    }

    private func runPipCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        guard let sub = args.first else {
            return ("usage: pip [install <pkg...> | list | freeze | show <pkg> | uninstall <pkg>]", true)
        }
        switch sub {
        case "install":
            let specs = Array(args.dropFirst())
            let directory = (try? container.workspace.resolveWorkspacePath(commandDirectory)) ?? container.workspace.filesRootURL
            return await container.pythonRuntime.pipInstall(specs: specs, workingDir: directory)
        case "list":
            let pkgs = container.pythonRuntime.pipList()
            if pkgs.isEmpty { return ("(no third-party packages installed in site-packages)", true) }
            let rows = ["Package                  Version", "------------------------ --------"] + pkgs.map {
                "\($0.name.padding(toLength: 24, withPad: " ", startingAt: 0)) \($0.version)"
            }
            return (rows.joined(separator: "\n"), true)
        case "freeze":
            let pkgs = container.pythonRuntime.pipList()
            return (pkgs.map { "\($0.name)==\($0.version)" }.joined(separator: "\n"), true)
        case "show":
            guard let name = args.dropFirst().first else { return ("usage: pip show <pkg>", false) }
            if let meta = container.pythonRuntime.pipShow(name) { return (meta, true) }
            return ("WARNING: Package(s) not found: \(name)", false)
        case "uninstall", "remove":
            let names = args.dropFirst().filter { !$0.hasPrefix("-") }
            guard let name = names.first else { return ("usage: pip uninstall <pkg>", false) }
            return await container.pythonRuntime.pipUninstall(name)
        default:
            return ("pip: unsupported subcommand '\(sub)'", false)
        }
    }

    private func runNodeJSCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        let env = Self.agentCommand ? [:] : self.env
        guard !args.isEmpty else { return ("JavaScriptCore ES6 Runtime (usage: node -e \"<code>\" | node <file.js>)", true) }
        if args[0] == "-v" || args[0] == "--version" {
            return ("JavaScriptCore (iOS \(UIDevice.current.systemVersion) ES6)", true)
        }
        if args[0] == "-e" || args[0] == "-c" {
            let expr = args.dropFirst().joined(separator: " ")
            let wrapped = expr.contains("return ") ? expr : "return (\(expr));"
            let res = await container.jsRuntime.evaluateScript(wrapped, environment: env)
            if let err = res.error { return ("js error: \(err)", false) }
            return (formatJSOutput(res), true)
        }
        let targetFile = (args[0] == "-f" && args.count >= 2) ? args[1] : args[0]
        if let code = try? container.workspace.readFile(resolveRelativePath(targetFile)) {
            let res = await container.jsRuntime.evaluateScript(code, environment: env)
            if let err = res.error { return ("js error: \(err)", false) }
            return (formatJSOutput(res), true)
        }
        let expr = args.joined(separator: " ")
        let wrapped = expr.contains("return ") ? expr : "return (\(expr));"
        let res = await container.jsRuntime.evaluateScript(wrapped, environment: env)
        if let err = res.error { return ("js error: \(err)", false) }
        return (formatJSOutput(res), true)
    }

    // MARK: - Subcommands (curl, pkg, agent, cam)

    private func runCurl(args: [String]) async -> (output: String, succeeded: Bool) {
        var method = "GET"
        var headers: [String: String] = [:]
        var body: String?
        var urlStr: String?

        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "-X", i + 1 < args.count { method = args[i + 1].uppercased(); i += 2 }
            else if a == "-H", i + 1 < args.count {
                let header = args[i + 1]
                if let colon = header.firstIndex(of: ":") {
                    headers[header[..<colon].trimmingCharacters(in: .whitespaces)] = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                i += 2
            } else if (a == "-d" || a == "--data"), i + 1 < args.count {
                body = args[i + 1]
                if method == "GET" { method = "POST" }
                i += 2
            } else if a.hasPrefix("-") { i += 1 }
            else { urlStr = a; i += 1 }
        }

        guard let target = urlStr, let url = URL(string: target) else {
            return ("usage: curl [-X METHOD] [-H 'Key: Value'] [-d BODY] <url>", false)
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let body = body { req.httpBody = Data(body.utf8) }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
            return ("HTTP \(code)\n\(text.prefix(4000))", (200...399).contains(code))
        } catch {
            return ("curl: \(error.localizedDescription)", false)
        }
    }

    private func runPkg(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        guard let sub = args.first else {
            return ("usage: pkg [list | search [q] | install <name> | install-url <json_url> | remove <name>]", true)
        }
        switch sub {
        case "list":
            let py = container.pythonRuntime.pipList().map { "[pip] \($0.name)==\($0.version)" }
            let plugins = container.plugins.map { "[js-tool] \($0.name) v\($0.version) (\($0.isEnabled ? "on" : "off"))" }
            let agents = container.agents.map { "[ai-agent] \($0.id) — \($0.name)" }
            return ((agents + plugins + py).joined(separator: "\n"), true)

        case "search":
            let q = args.dropFirst().joined(separator: " ")
            let matches = Self.builtInCatalog.filter {
                q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.summary.localizedCaseInsensitiveContains(q)
            }
            if matches.isEmpty { return ("No packages matching '\(q)'.", true) }
            return (matches.map { "\($0.name) [\($0.category)] — \($0.summary)" }.joined(separator: "\n"), true)

        case "install":
            guard let name = args.dropFirst().first else { return ("usage: pkg install <package-name>", false) }
            guard let pkg = Self.builtInCatalog.first(where: { $0.name == name || $0.id == name }) else {
                return ("pkg: package '\(name)' not found in catalog. Try `pip install \(name)` for PyPI Python packages.", false)
            }
            switch pkg.kind {
            case .pipBundle(let pkgs):
                return await container.pythonRuntime.pipInstall(specs: pkgs)
            case .jsPlugin(let plugin):
                container.upsertPlugin(plugin)
                return ("Installed js-tool '\(plugin.name)'.", true)
            case .agentProfile(let profile):
                container.upsertAgent(profile)
                return ("Installed ai-agent '\(profile.name)' (id: \(profile.id)).", true)
            }

        case "install-url":
            guard let urlStr = args.dropFirst().first, let url = URL(string: urlStr) else {
                return ("usage: pkg install-url <https://.../manifest.json>", false)
            }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                let decoder = JSONDecoder()
                if let plugin = try? decoder.decode(JSToolPlugin.self, from: data) {
                    container.upsertPlugin(plugin)
                    return ("Installed remote JS plugin '\(plugin.name)' v\(plugin.version).", true)
                }
                if let agent = try? decoder.decode(AgentProfile.self, from: data) {
                    container.upsertAgent(agent)
                    return ("Installed remote AI agent '\(agent.name)' (id: \(agent.id)).", true)
                }
                return ("pkg: JSON did not match JSToolPlugin or AgentProfile schema.", false)
            } catch {
                return ("pkg: download failed: \(error.localizedDescription)", false)
            }

        case "remove", "uninstall":
            guard let name = args.dropFirst().first else { return ("usage: pkg remove <name>", false) }
            if let plugin = container.plugins.first(where: { $0.name == name || $0.id == name }) {
                container.deletePlugin(id: plugin.id)
                return ("Removed js-tool '\(plugin.name)'.", true)
            }
            if let agent = container.agents.first(where: { ($0.id == name || $0.name == name) && !$0.isBuiltIn }) {
                container.deleteAgent(id: agent.id)
                return ("Removed ai-agent '\(agent.name)'.", true)
            }
            return await container.pythonRuntime.pipUninstall(name)

        default:
            return ("pkg: unknown subcommand '\(sub)'", false)
        }
    }

    private func runAgentCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        guard let first = args.first else {
            return ("Active agent: \(container.activeAgent.name) (\(container.activeAgent.id))\nShortcuts: `codex` (ChatGPT) | `agy` (Gemini)\nUsage: agent list | agent use <id> | agent run <prompt> | agent provider list", true)
        }
        switch first {
        case "list":
            let rows = container.agents.map { a in
                let mark = (a.id == container.selectedAgentID) ? "*" : " "
                return "\(mark) \(a.id) | \(a.name) [provider=\(a.providerID)]"
            }
            return (rows.joined(separator: "\n"), true)
        case "use":
            guard let id = args.dropFirst().first else { return ("usage: agent use <agent_id>", false) }
            guard let match = container.agents.first(where: { $0.id == id || $0.name.lowercased() == id.lowercased() }) else {
                return ("agent: '\(id)' not found. Run 'agent list'.", false)
            }
            container.selectedAgentID = match.id
            return ("Switched active agent to \(match.name) (\(match.id)).", true)
        case "provider":
            let sub = args.dropFirst().first ?? "list"
            if sub == "list" {
                let rows = container.providers.map { p in
                    let hasKey = !KeychainStore.shared.load(p.apiKeyKeychainID).isEmpty
                    return "\(p.id) | \(p.name) | model=\(p.defaultModel) | key=\(hasKey ? "set" : "empty")"
                }
                return (rows.joined(separator: "\n"), true)
            } else if sub == "set-key", args.count >= 4 {
                guard let provider = container.providers.first(where: { $0.id == args[2] }) else { return ("provider '\(args[2])' not found", false) }
                _ = KeychainStore.shared.save(args[3], for: provider.apiKeyKeychainID)
                return ("Saved API key in Keychain for provider '\(args[2])'.", true)
            }
            return ("usage: agent provider [list | set-key <id> <key>]", false)
        default:
            let prompt = (first == "run") ? args.dropFirst().joined(separator: " ") : args.joined(separator: " ")
            guard !prompt.isEmpty else { return ("usage: agent run <prompt>", false) }
            let agent = container.activeAgent
            let provider = container.provider(for: agent)
            let result = await container.agentRuntime.runTurn(
                agent: agent,
                provider: provider,
                history: [],
                userPrompt: prompt,
                onStatus: { [weak self] status in self?.appendLine("  · \(status)") }
            )
            var outParts: [String] = []
            for tc in result.toolRecords {
                outParts.append("[\(tc.succeeded ? "OK" : "ERR") tool:\(tc.name) \(tc.durationMs)ms]\n\(tc.output.prefix(400))")
            }
            outParts.append("[\(agent.name)]\n\(result.assistantMessage.content)")
            return (outParts.joined(separator: "\n\n"), true)
        }
    }

    private func runCamCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        let sub = args.first ?? "status"
        switch sub {
        case "status":
            return (container.camera.statusSummaryJSON(), true)
        case "rec", "start":
            let blackout = !args.contains("--preview")
            await container.camera.startRecording(forceBlackout: blackout)
            return ("Camera recording started (blackout=\(blackout)).", true)
        case "stop":
            container.camera.stopRecording()
            return ("Camera recording stopped.", true)
        case "list":
            container.camera.refreshRecordings()
            if container.camera.recordings.isEmpty { return ("(no recordings)", true) }
            return (container.camera.recordings.map {
                String(format: "%@ | %.1fs | %.2f MB", $0.fileName, $0.durationSeconds, Double($0.sizeBytes) / 1_048_576.0)
            }.joined(separator: "\n"), true)
        default:
            return ("usage: cam [status | rec [--blackout|--preview] | stop | list]", false)
        }
    }

    private func runWebCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        let sub = args.first ?? "status"
        switch sub {
        case "status":
            let srv = container.webServer
            if srv.isRunning {
                return ("Web server running: \(srv.localURLString) | LAN: \(srv.lanURLString ?? "n/a") -> /\(srv.servedRelativeDir)", true)
            }
            return ("Web server stopped. Start with: web serve [dir] [port]", true)
        case "serve", "start":
            let dir = args.count >= 2 ? resolveRelativePath(args[1]) : commandDirectory
            let port = args.count >= 3 ? (UInt16(args[2]) ?? 8080) : 8080
            let ok = container.webServer.start(relativeDir: dir, port: port)
            return (ok ? "Serving /\(dir.isEmpty ? "Workspace" : dir) at \(container.webServer.localURLString) (LAN: \(container.webServer.lanURLString ?? "n/a"))" : container.webServer.statusMessage, ok)
        case "stop":
            container.webServer.stop()
            return ("Web server stopped.", true)
        case "new", "init":
            let dir = args.count >= 2 ? resolveRelativePath(args[1]) : "web-demo"
            do {
                let entry = try container.webServer.scaffoldStarterWebProject(in: dir)
                return ("Created starter HTML/CSS/JS project at \(entry). Run `web serve \(dir)` or open Workbench -> Web Studio.", true)
            } catch {
                return ("web new failed: \(error.localizedDescription)", false)
            }
        default:
            return ("usage: web [status | serve [dir] [port] | stop | new [dir]]", false)
        }
    }

    private func runWebPkgCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        guard args.count >= 2, args[0] == "install" else {
            return ("usage: web-pkg install <npm_package[@ver]> [target_dir]\nExample: web-pkg install alpinejs web-demo/vendor", true)
        }
        let pkgSpec = args[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let targetDir = args.count >= 3 ? resolveRelativePath(args[2]) : (commandDirectory.isEmpty ? "vendor" : "\(commandDirectory)/vendor")
        guard let encoded = pkgSpec.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://cdn.jsdelivr.net/npm/\(encoded)") else {
            return ("web-pkg: invalid package name '\(pkgSpec)'", false)
        }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), let text = String(data: data, encoding: .utf8) else {
                return ("web-pkg: CDN returned HTTP \(code) for \(pkgSpec)", false)
            }
            let safeName = pkgSpec.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "@", with: "-")
            let ext = (resp.mimeType?.contains("css") == true) ? "css" : "js"
            let relPath = "\(targetDir)/\(safeName).\(ext)"
            try container.workspace.writeFile(relPath, content: text)
            return ("Installed \(pkgSpec) -> \(relPath) (\(data.count) bytes, offline-ready).", true)
        } catch {
            return ("web-pkg: \(error.localizedDescription)", false)
        }
    }

    private func runAudioCLI(args: [String], container: AppContainer) async -> (output: String, succeeded: Bool) {
        let sub = args.first ?? "list"
        switch sub {
        case "start":
            let ok = await container.audio.startRecording()
            return (container.audio.statusMessage, ok)
        case "stop":
            container.audio.stopRecording()
            return ("Audio recording stopped and saved.", true)
        case "list":
            container.audio.refreshClips()
            if container.audio.clips.isEmpty { return ("(no audio recordings)", true) }
            return (container.audio.clips.map {
                String(format: "%@ | %.1fs | %.2f MB", $0.fileName, $0.durationSeconds, Double($0.sizeBytes) / 1_048_576.0)
            }.joined(separator: "\n"), true)
        default:
            return ("usage: rec [start | stop | list]", false)
        }
    }

    private func runInspectCLI(args: [String], container: AppContainer) -> (output: String, succeeded: Bool) {
        guard let target = args.first else { return ("usage: inspect <file>", false) }
        do {
            let url = try container.workspace.resolveWorkspacePath(resolveRelativePath(target))
            let sha = FileInspectorService.sha256Hex(url: url)
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            var lines = ["File: \(target)", "Size: \(size) bytes", "SHA-256: \(sha)"]
            if let machO = FileInspectorService.inspectMachO(url: url) {
                lines.append("Mach-O: \(machO.format) | \(machO.fileType) | archs=\(machO.architectures.joined(separator: ",")) | signed=\(machO.hasCodeSignature) | dylibs=\(machO.dylibs.count)")
            }
            let ext = url.pathExtension.lowercased()
            if ["sqlite", "sqlite3", "db"].contains(ext) {
                let tables = FileInspectorService.sqliteTables(url: url)
                lines.append("SQLite tables (\(tables.count)): \(tables.joined(separator: ", "))")
            } else if ext == "plist" {
                if let p = try? FileInspectorService.readPlistAsXML(url: url) {
                    lines.append("Plist format: \(p.format == .binary ? "Binary" : "XML") (\(p.xml.utf8.count) B XML)")
                }
            }
            return (lines.joined(separator: "\n"), true)
        } catch {
            return ("inspect: \(error.localizedDescription)", false)
        }
    }

    // MARK: - Parser & Path Helpers

    private func formatJSOutput(_ res: JSExecutionResult) -> String {
        var parts: [String] = []
        if !res.logs.isEmpty { parts.append(res.logs.joined(separator: "\n")) }
        if !res.output.isEmpty && res.output != res.logs.joined(separator: "\n") { parts.append(res.output) }
        return parts.joined(separator: "\n")
    }

    private func resolveRelativePath(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" || trimmed == "/" { return "" }
        let base = trimmed.hasPrefix("/")
            ? String(trimmed.dropFirst())
            : (commandDirectory.isEmpty ? trimmed : "\(commandDirectory)/\(trimmed)")
        var stack: [String] = []
        for comp in base.split(separator: "/") {
            let s = String(comp)
            if s == "." || s.isEmpty { continue }
            if s == ".." { if !stack.isEmpty { stack.removeLast() } }
            else { stack.append(s) }
        }
        return stack.joined(separator: "/")
    }

}
