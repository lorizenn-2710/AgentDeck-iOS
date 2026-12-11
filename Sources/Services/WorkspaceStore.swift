import Foundation

enum WorkspaceError: LocalizedError {
    case invalidPath
    case fileNotFound(String)
    case changedFile
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidPath: return "Path escapes workspace sandbox."
        case .fileNotFound(let p): return "File not found: \(p)"
        case .changedFile: return "The file changed since it was opened. Reload before overwriting."
        case .encodingFailed: return "Failed to encode or decode UTF-8 text."
        }
    }
}

// JSON codecs are used only on queue; URLs are immutable and file operations use Foundation's thread-safe FileManager.
final class WorkspaceStore: @unchecked Sendable {
    /// Bump when a persisted JSON shape changes; `migrateIfNeeded` runs first.
    static let schemaVersion = 1
    let rootURL: URL
    let filesRootURL: URL
    let recordingsURL: URL
    let configURL: URL
    let attachmentsURL: URL

    private let fm = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let queue = DispatchQueue(label: "com.astrix.agentdeck.workspace", qos: .userInitiated)

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!.resolvingSymlinksInPath()
        self.rootURL = docs.appendingPathComponent("AgentDeck", isDirectory: true)
        self.filesRootURL = rootURL.appendingPathComponent("Workspace", isDirectory: true)
        self.recordingsURL = rootURL.appendingPathComponent("Recordings", isDirectory: true)
        self.configURL = rootURL.appendingPathComponent("Config", isDirectory: true)

        self.attachmentsURL = rootURL.appendingPathComponent("Attachments", isDirectory: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        ensureDirectories()
        ensureSchemaFile()
        seedReadmeIfMissing()
    }

    func imageURL(_ image: ImageAttachment) -> URL {
        attachmentsURL.appendingPathComponent(image.filename)
    }

    private func ensureDirectories() {
        for dir in [rootURL, filesRootURL, recordingsURL, configURL, attachmentsURL] {
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }

    /// Records the on-disk schema so a future release can migrate instead of
    /// silently decoding old files with new defaults.
    private func ensureSchemaFile() {
        let url = configURL.appendingPathComponent("schema.json")
        guard !fm.fileExists(atPath: url.path) else { return }
        let payload: [String: Any] = ["version": Self.schemaVersion]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func seedReadmeIfMissing() {
        let welcomePath = filesRootURL.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: welcomePath.path) {
            let text = """
            AgentDeck Workspace
            -------------------
            Files here are accessible both to installed AI Agents (list_files / read_file / write_file)
            and to the iOS Files app (On My iPhone -> AgentDeck -> AgentDeck -> Workspace).
            """
            try? text.write(to: welcomePath, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Sandbox Path Resolution

    func resolveWorkspacePath(_ relativePath: String) throws -> URL {
        let cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.utf8.contains(0) else { throw WorkspaceError.invalidPath }
        let candidate = cleaned.isEmpty
            ? filesRootURL
            : filesRootURL.appendingPathComponent(cleaned)
        guard (try? fm.destinationOfSymbolicLink(atPath: rootURL.path)) == nil,
              (try? fm.destinationOfSymbolicLink(atPath: filesRootURL.path)) == nil else { throw WorkspaceError.invalidPath }
        let standardizedRoot = filesRootURL.standardizedFileURL.path
        let standardizedTarget = candidate.standardizedFileURL.path
        guard standardizedTarget == standardizedRoot || standardizedTarget.hasPrefix(standardizedRoot + "/") else {
            throw WorkspaceError.invalidPath
        }
        let resolvedRoot = filesRootURL.resolvingSymlinksInPath().path
        // Reject links in every existing ancestor, including dangling links and
        // links with a child path that has not been created yet.
        let suffix = standardizedTarget.dropFirst(standardizedRoot.count)
        var ancestor = filesRootURL
        for part in suffix.split(separator: "/") {
            ancestor.appendPathComponent(String(part))
            if (try? fm.destinationOfSymbolicLink(atPath: ancestor.path)) != nil {
                throw WorkspaceError.invalidPath
            }
        }
        let resolved = candidate.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.path == resolvedRoot || resolved.path.hasPrefix(resolvedRoot + "/") else {
            throw WorkspaceError.invalidPath
        }
        return candidate.standardizedFileURL
    }

    static func requireRegularFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard url.isFileURL, values.isRegularFile == true, values.isSymbolicLink != true else {
            throw WorkspaceError.invalidPath
        }
    }

    func listFiles(in relativeDir: String = "") throws -> [WorkspaceFileItem] {
        let dirURL = try resolveWorkspacePath(relativeDir)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        let basePrefix = filesRootURL.standardizedFileURL.path + "/"

        return contents.compactMap { url in
            let values = try? url.resourceValues(forKeys: keys)
            let full = url.standardizedFileURL.path
            let rel = full.hasPrefix(basePrefix) ? String(full.dropFirst(basePrefix.count)) : url.lastPathComponent
            return WorkspaceFileItem(
                relativePath: rel,
                name: url.lastPathComponent,
                isDirectory: values?.isDirectory ?? false,
                sizeBytes: Int64(values?.fileSize ?? 0),
                modifiedAt: values?.contentModificationDate ?? Date()
            )
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func listAllFilesRecursive() -> [WorkspaceFileItem] {
        guard let enumerator = fm.enumerator(
            at: filesRootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let basePrefix = filesRootURL.standardizedFileURL.path + "/"
        var items: [WorkspaceFileItem] = []

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let full = url.standardizedFileURL.path
            let rel = full.hasPrefix(basePrefix) ? String(full.dropFirst(basePrefix.count)) : url.lastPathComponent
            items.append(WorkspaceFileItem(
                relativePath: rel,
                name: url.lastPathComponent,
                isDirectory: values?.isDirectory ?? false,
                sizeBytes: Int64(values?.fileSize ?? 0),
                modifiedAt: values?.contentModificationDate ?? Date()
            ))
        }
        return items.sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
    }

    func readFile(_ relativePath: String) throws -> String {
        let url = try resolveWorkspacePath(relativePath)
        guard fm.fileExists(atPath: url.path) else {
            throw WorkspaceError.fileNotFound(relativePath)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    func createFile(_ relativePath: String, content: String) throws {
        try queue.sync {
            let url = try resolveWorkspacePath(relativePath)
            guard !fm.fileExists(atPath: url.path) else { throw WorkspaceError.changedFile }
            try writeFileUnlocked(relativePath, content: content)
        }
    }

    func replaceFile(_ relativePath: String, expected: String, content: String) throws {
        try queue.sync {
            guard try readFile(relativePath) == expected else { throw WorkspaceError.changedFile }
            try writeFileUnlocked(relativePath, content: content)
        }
    }

    func writeFile(_ relativePath: String, content: String) throws {
        try queue.sync { try writeFileUnlocked(relativePath, content: content) }
    }

    private func writeFileUnlocked(_ relativePath: String, content: String) throws {
        let url = try resolveWorkspacePath(relativePath)
        let parent = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    func deleteFile(_ relativePath: String) throws {
        let url = try resolveWorkspacePath(relativePath)
        guard url.path != filesRootURL.standardizedFileURL.path else {
            throw WorkspaceError.invalidPath
        }
        guard fm.fileExists(atPath: url.path) else {
            throw WorkspaceError.fileNotFound(relativePath)
        }
        try fm.removeItem(at: url)
    }

    // MARK: - Key-Value Memory Store

    private var kvURL: URL { configURL.appendingPathComponent("kv_memory.json") }

    func kvReadAll() -> [String: String] {
        queue.sync {
            guard let data = try? Data(contentsOf: kvURL),
                  let dict = try? decoder.decode([String: String].self, from: data) else {
                return [:]
            }
            return dict
        }
    }

    func kvGet(_ key: String) -> String? {
        kvReadAll()[key]
    }

    func kvSet(_ key: String, value: String) {
        queue.sync {
            var dict: [String: String] = [:]
            if let data = try? Data(contentsOf: kvURL),
               let loaded = try? decoder.decode([String: String].self, from: data) {
                dict = loaded
            }
            dict[key] = value
            if let data = try? encoder.encode(dict) {
                try? data.write(to: kvURL, options: .atomic)
            }
        }
    }

    // MARK: - Structured Config Persistence

    @discardableResult
    func saveJSON<T: Encodable>(_ value: T, fileName: String) -> Bool {
        queue.sync {
            do {
                let data = try encoder.encode(value)
                try data.write(to: configURL.appendingPathComponent(fileName), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                return true
            } catch { return false }
        }
    }

    func saveCheckpoint(_ value: AgentCheckpoint, named name: String) throws {
        try queue.sync {
            let data = try encoder.encode(value)
            try data.write(to: configURL.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func removeCheckpoint(named name: String) {
        queue.sync { try? fm.removeItem(at: configURL.appendingPathComponent(name)) }
    }

    func loadJSON<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        queue.sync {
            ensureSchemaFile()
            let target = configURL.appendingPathComponent(fileName)
            guard let data = try? Data(contentsOf: target) else { return nil }
            do {
                return try decoder.decode(type, from: data)
            } catch {
                // Never lose user data when a shape changes: keep a timestamped
                // copy before the caller falls back to built-in defaults.
                let backup = configURL.appendingPathComponent("backup", isDirectory: true)
                try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
                let stamp = ISO8601DateFormatter().string(from: Date())
                    .replacingOccurrences(of: ":", with: "-")
                try? fm.copyItem(at: target, to: backup.appendingPathComponent("\(fileName).\(stamp).bak"))
                return nil
            }
        }
    }

    // MARK: - Disk Metrics

    func availableDiskBytes() -> Int64 {
        let values = try? fm.attributesOfFileSystem(forPath: rootURL.path)
        return (values?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }
}
