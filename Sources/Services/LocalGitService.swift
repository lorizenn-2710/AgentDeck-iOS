import Foundation
import CryptoKit

struct LocalGitCommit: Codable {
    let hash: String
    let parent: String?
    let timestamp: Date
    let message: String
    let files: [String: String] // relativePath -> blob sha256
}

struct LocalGitIndex: Codable {
    var staged: [String: String] // relativePath -> blob sha256
    var head: String?
    var commits: [LocalGitCommit]
}

final class LocalGitService {
    private let workspace: WorkspaceStore
    private let fm = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    private var repoDir: URL { workspace.filesRootURL.appendingPathComponent(".agentgit", isDirectory: true) }
    private var objectsDir: URL { repoDir.appendingPathComponent("objects", isDirectory: true) }
    private var indexURL: URL { repoDir.appendingPathComponent("index.json") }

    func run(args: [String]) -> (output: String, succeeded: Bool) {
        do {
            _ = try workspace.resolveWorkspacePath(".agentgit/objects")
            _ = try workspace.resolveWorkspacePath(".agentgit/index.json")
            return try runChecked(args: args)
        } catch {
            return ("git: \(error.localizedDescription)", false)
        }
    }

    private func runChecked(args: [String]) throws -> (output: String, succeeded: Bool) {
        guard let sub = args.first else {
            return ("usage: git [init | status | add <.|file> | commit -m <msg> | log | diff | checkout <hash>]", true)
        }
        switch sub {
        case "init":
            return initRepo()
        case "status":
            return status()
        case "add":
            return try add(paths: Array(args.dropFirst()))
        case "commit":
            if let mIdx = args.firstIndex(of: "-m"), mIdx + 1 < args.count {
                return try commit(message: args[mIdx + 1])
            }
            return ("usage: git commit -m \"message\"", false)
        case "log":
            return log()
        case "diff":
            return diff(targetFile: args.dropFirst().first)
        case "checkout":
            guard let hash = args.dropFirst().first else { return ("usage: git checkout <commit_hash_prefix>", false) }
            return try checkout(prefix: hash)
        default:
            return ("git: unsupported subcommand '\(sub)'. Supported: init, status, add, commit, log, diff, checkout", false)
        }
    }

    private func initRepo() -> (String, Bool) {
        do {
            try fm.createDirectory(at: objectsDir, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: indexURL.path) {
                let idx = LocalGitIndex(staged: [:], head: nil, commits: [])
                try saveIndex(idx)
            }
            return ("Initialized AgentDeck local git repository in /Workspace/.agentgit/", true)
        } catch {
            return ("git init failed: \(error.localizedDescription)", false)
        }
    }

    private func loadIndex() -> LocalGitIndex? {
        guard let data = try? Data(contentsOf: indexURL) else { return nil }
        return try? decoder.decode(LocalGitIndex.self, from: data)
    }

    private func saveIndex(_ index: LocalGitIndex) throws {
        try encoder.encode(index).write(to: indexURL, options: .atomic)
    }

    private func objectURL(_ hash: String) throws -> URL {
        guard hash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else {
            throw WorkspaceError.invalidPath
        }
        return try workspace.resolveWorkspacePath(".agentgit/objects/" + hash)
    }

    private func storeBlob(_ data: Data) throws -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let url = try objectURL(hash)
        if !fm.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        return hash
    }

    private func readBlob(_ hash: String) -> String? {
        guard let objURL = try? objectURL(hash), let data = try? Data(contentsOf: objURL) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func workspaceFilesMap() -> [String: Data] {
        var map: [String: Data] = [:]
        for item in workspace.listAllFilesRecursive() where !item.isDirectory {
            if item.relativePath.hasPrefix(".agentgit") { continue }
            if let url = try? workspace.resolveWorkspacePath(item.relativePath),
               let data = try? Data(contentsOf: url) {
                map[item.relativePath] = data
            }
        }
        return map
    }

    private func add(paths: [String]) throws -> (String, Bool) {
        guard var idx = loadIndex() else {
            return ("fatal: not a git repository (run 'git init' first)", false)
        }
        guard !paths.isEmpty else { return ("usage: git add <.|file>", false) }
        let allFiles = workspaceFilesMap()
        var added = 0
        if paths.contains(".") || paths.contains("-A") {
            idx.staged = [:]
            for (path, data) in allFiles {
                idx.staged[path] = try storeBlob(data)
                added += 1
            }
        } else {
            for p in paths {
                if let data = allFiles[p] {
                    idx.staged[p] = try storeBlob(data)
                    added += 1
                } else {
                    idx.staged.removeValue(forKey: p)
                }
            }
        }
        try saveIndex(idx)
        return ("Staged \(added) file(s).", true)
    }

    private func commit(message: String) throws -> (String, Bool) {
        guard var idx = loadIndex() else {
            return ("fatal: not a git repository (run 'git init' first)", false)
        }
        guard idx.staged != (idx.commits.first(where: { $0.hash == idx.head })?.files ?? [:]) else {
            return ("nothing staged to commit (run 'git add .' first)", false)
        }
        let seed = "\(idx.head ?? "root")|\(Date().timeIntervalSince1970)|\(message)|\(idx.staged.count)"
        let hash = String(SHA256.hash(data: Data(seed.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12))
        let commit = LocalGitCommit(hash: hash, parent: idx.head, timestamp: Date(), message: message, files: idx.staged)
        idx.commits.insert(commit, at: 0)
        idx.head = hash
        try saveIndex(idx)
        return ("[\(hash)] \(message) (\(commit.files.count) files)", true)
    }

    private func status() -> (String, Bool) {
        guard let idx = loadIndex() else {
            return ("fatal: not a git repository (run 'git init' first)", false)
        }
        let headFiles = idx.commits.first(where: { $0.hash == idx.head })?.files ?? [:]
        let current = workspaceFilesMap()

        var stagedChanges: [String] = []
        var unstagedChanges: [String] = []
        var untracked: [String] = []

        for path in Set(headFiles.keys).union(idx.staged.keys).sorted() where headFiles[path] != idx.staged[path] {
            let label = idx.staged[path] == nil ? "deleted" : headFiles[path] == nil ? "added" : "modified"
            stagedChanges.append("  \(label): \(path)")
        }
        for (path, hash) in idx.staged.sorted(by: { $0.key < $1.key }) {
            if let data = current[path] {
                let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if actual != hash { unstagedChanges.append("  modified: \(path)") }
            } else {
                unstagedChanges.append("  deleted:  \(path)")
            }
        }
        for path in current.keys.sorted() where idx.staged[path] == nil {
            untracked.append("  ??        \(path)")
        }

        var lines: [String] = ["On HEAD \(idx.head ?? "(unborn)")"]
        if !stagedChanges.isEmpty { lines.append("Changes to be committed:\n" + stagedChanges.joined(separator: "\n")) }
        if !unstagedChanges.isEmpty { lines.append("Changes not staged:\n" + unstagedChanges.joined(separator: "\n")) }
        if !untracked.isEmpty { lines.append("Untracked files:\n" + untracked.joined(separator: "\n")) }
        if lines.count == 1 { lines.append("working tree clean") }
        return (lines.joined(separator: "\n\n"), true)
    }

    private func log() -> (String, Bool) {
        guard let idx = loadIndex() else {
            return ("fatal: not a git repository", false)
        }
        if idx.commits.isEmpty { return ("(no commits yet)", true) }
        let df = ISO8601DateFormatter()
        let out = idx.commits.map { c in
            "commit \(c.hash)\nDate:   \(df.string(from: c.timestamp))\nFiles:  \(c.files.count)\n\n    \(c.message)"
        }.joined(separator: "\n\n")
        return (out, true)
    }

    private func diff(targetFile: String?) -> (String, Bool) {
        guard let idx = loadIndex() else {
            return ("fatal: not a git repository", false)
        }
        let headFiles = idx.commits.first(where: { $0.hash == idx.head })?.files ?? idx.staged
        let current = workspaceFilesMap()
        var diffs: [String] = []

        for path in Set(headFiles.keys).union(current.keys).sorted() {
            if let filter = targetFile, filter != path { continue }
            let oldText = headFiles[path].flatMap(readBlob)
            let newText = current[path].flatMap { String(data: $0, encoding: .utf8) }
            if headFiles[path] != nil && oldText == nil || current[path] != nil && newText == nil {
                diffs.append("Binary or unreadable file: \(path)")
            } else if oldText != newText {
                diffs.append(Self.simpleUnifiedDiff(
                    oldName: oldText == nil ? "/dev/null" : "a/\(path)",
                    newName: newText == nil ? "/dev/null" : "b/\(path)",
                    oldText: oldText ?? "", newText: newText ?? ""
                ))
            }
        }
        return (diffs.isEmpty ? "(no diff)" : diffs.joined(separator: "\n"), true)
    }

    private func checkout(prefix: String) throws -> (String, Bool) {
        guard var index = loadIndex() else { return ("fatal: not a git repository", false) }
        let matches = index.commits.filter { !prefix.isEmpty && $0.hash.hasPrefix(prefix) }
        guard matches.count == 1, let commit = matches.first else {
            return ("Commit prefix is missing or ambiguous.", false)
        }
        let head = index.commits.first { $0.hash == index.head }?.files ?? [:]
        guard index.staged == head else { return ("Commit staged changes before switching snapshots.", false) }
        let current = workspaceFilesMap()
        for (path, hash) in head {
            guard let data = current[path],
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else {
                return ("Commit or restore local changes before checkout: \(path)", false)
            }
        }
        let paths = Set(head.keys).union(commit.files.keys).sorted()
        var edits: [(URL, Data?, Data?)] = []
        for path in paths where head[path] != commit.files[path] {
            guard head[path] != nil || current[path] == nil else {
                return ("Untracked file would be overwritten: \(path)", false)
            }
            let url = try workspace.resolveWorkspacePath(path)
            let target: Data?
            if let hash = commit.files[path] { target = try Data(contentsOf: objectURL(hash)) }
            else { target = nil }
            edits.append((url, current[path], target))
        }
        var applied: [(URL, Data?, Data?)] = []
        do {
            for edit in edits {
                if let data = edit.2 {
                    try fm.createDirectory(at: edit.0.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: edit.0, options: .atomic)
                } else {
                    try fm.removeItem(at: edit.0)
                }
                applied.append(edit)
            }
            index.head = commit.hash
            index.staged = commit.files
            try saveIndex(index)
        } catch {
            var rollbackFailures: [String] = []
            for (url, previous, _) in applied.reversed() {
                do {
                    if let previous { try previous.write(to: url, options: .atomic) }
                    else { try fm.removeItem(at: url) }
                } catch { rollbackFailures.append(url.lastPathComponent) }
            }
            if !rollbackFailures.isEmpty { return ("Checkout recovery required for: " + rollbackFailures.joined(separator: ", "), false) }
            throw error
        }
        return ("Checked out \(commit.hash) · \(applied.count) file changes", true)
    }

    static func simpleUnifiedDiff(oldName: String, newName: String, oldText: String, newText: String) -> String {
        guard oldText != newText else { return "(no changes)" }
        func lines(_ text: String) -> [String] {
            guard !text.isEmpty else { return [] }
            let pieces = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            return pieces.dropLast().map { $0 + "\n" } + (pieces.last?.isEmpty == false ? Array(pieces.suffix(1)) : [])
        }
        let old = lines(oldText)
        let new = lines(newText)
        let prefix = zip(old, new).prefix { $0.0 == $0.1 }.count
        let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0.0 == $0.1 }.count
        let start = max(0, prefix - 3)
        let oldEnd = old.count - max(0, suffix - 3)
        let newEnd = new.count - max(0, suffix - 3)
        let a = Array(old[start..<oldEnd])
        let b = Array(new[start..<newEnd])
        let oldRange = "\(a.isEmpty ? start : start + 1),\(a.count)"
        let newRange = "\(b.isEmpty ? start : start + 1),\(b.count)"
        var output = "--- \(oldName)\n+++ \(newName)\n@@ -\(oldRange) +\(newRange) @@\n"

        func emit(_ marker: String, _ line: String) {
            output += marker + line
            if !line.hasSuffix("\n") { output += "\n\\ No newline at end of file\n" }
        }

        if a.count <= 400_000 / max(1, b.count) {
            let change = b.difference(from: a)
            var removals = Set<Int>()
            var insertions = Set<Int>()
            for item in change {
                switch item {
                case .remove(let offset, _, _): removals.insert(offset)
                case .insert(let offset, _, _): insertions.insert(offset)
                }
            }
            var i = 0
            var j = 0
            while i < a.count || j < b.count {
                if i < a.count && removals.contains(i) { emit("-", a[i]); i += 1 }
                else if j < b.count && insertions.contains(j) { emit("+", b[j]); j += 1 }
                else if i < a.count && j < b.count { emit(" ", a[i]); i += 1; j += 1 }
                else { break }
            }
        } else {
            for line in a { emit("-", line) }
            for line in b { emit("+", line) }
        }
        return output
    }
}
