import Foundation
import CryptoKit
import SQLite3

struct HexPageResult: Sendable {
    let offset: UInt64
    let totalSize: UInt64
    let lines: [String]
}

struct SQLiteQueryResult: Sendable {
    let columns: [String]
    let rows: [[String]]
    let error: String?
}

enum FileInspectorService {
    // MARK: - Paginated Hex Dump

    static func hexDump(url: URL, offset: UInt64, length: Int = 2048) throws -> HexPageResult {
        try requireRegularFile(url)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let totalSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let safeOffset = min(offset, totalSize)
        try handle.seek(toOffset: safeOffset)
        let size = Int(min(UInt64(max(0, min(65_536, length))), totalSize - safeOffset))
        let data = (try handle.read(upToCount: size)) ?? Data()
        let bytes = [UInt8](data)

        var lines: [String] = []
        var pos = 0
        while pos < bytes.count {
            let chunkEnd = min(pos + 16, bytes.count)
            let slice = bytes[pos..<chunkEnd]
            let addr = String(format: "%08llX", safeOffset + UInt64(pos))

            var hexPart = ""
            var asciiPart = ""
            for i in 0..<16 {
                if i < slice.count {
                    let b = slice[slice.startIndex + i]
                    hexPart += String(format: "%02X ", b)
                    asciiPart.append((32...126).contains(b) ? Character(UnicodeScalar(b)) : ".")
                } else {
                    hexPart += "   "
                    asciiPart.append(" ")
                }
                if i == 7 { hexPart += " " }
            }
            lines.append("\(addr)  \(hexPart) |\(asciiPart)|")
            pos += 16
        }
        return HexPageResult(offset: safeOffset, totalSize: totalSize, lines: lines)
    }

    static func sha256Hex(url: URL) throws -> String {
        try requireRegularFile(url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func inspectMachO(url: URL) -> MachOSummary? {
        guard (try? requireRegularFile(url)) != nil, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? MachOInspector.inspect(handle)
    }

    static func requireRegularFile(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard url.isFileURL, values.isRegularFile == true, values.isSymbolicLink != true else {
            throw WorkspaceError.invalidPath
        }
    }

    static func summary(url: URL, path: String) async throws -> String {
        let work = Task.detached(priority: .utility) {
            let sha = try sha256Hex(url: url)
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            var lines = ["File: \(path)", "Size: \(size) bytes", "SHA-256: \(sha)"]
            if let macho = inspectMachO(url: url) {
                lines.append("Mach-O: \(macho.format) | \(macho.fileType) | \(macho.architectures.joined(separator: ", ")) | LC_CODE_SIGNATURE: \(macho.hasCodeSignature) | dylibs: \(macho.dylibs.count)")
            }
            switch url.pathExtension.lowercased() {
            case "sqlite", "sqlite3", "db":
                let tables = sqliteTables(url: url)
                if let error = tables.error { lines.append("SQLite: \(error)") }
                else { lines.append("SQLite tables: \(tables.rows.compactMap(\.first).joined(separator: ", "))") }
            case "plist":
                let plist = try readPlistAsXML(url: url)
                lines.append("Plist format: \(plist.format) | \(plist.xml.utf8.count) B XML")
            default: break
            }
            return lines.joined(separator: "\n")
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    // MARK: - Binary & XML Property List Inspector

    static func readPlistAsXML(url: URL) throws -> (xml: String, format: PropertyListSerialization.PropertyListFormat) {
        try requireRegularFile(url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 1_048_577) ?? Data()
        guard data.count <= 1_048_576 else { throw CocoaError(.fileReadTooLarge) }
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        guard PropertyListSerialization.propertyList(obj, isValidFor: .xml) else { throw WorkspaceError.encodingFailed }
        let xmlData = try PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0)
        guard xmlData.count <= 2_097_152, let xml = String(data: xmlData, encoding: .utf8) else {
            throw WorkspaceError.encodingFailed
        }
        return (xml, format)
    }

    static func writeXMLToPlist(xml: String, to url: URL, format: PropertyListSerialization.PropertyListFormat) throws {
        try requireRegularFile(url)
        guard xml.utf8.count <= 2_097_152 else { throw CocoaError(.fileWriteOutOfSpace) }
        let obj = try PropertyListSerialization.propertyList(from: Data(xml.utf8), options: [], format: nil)
        guard PropertyListSerialization.propertyList(obj, isValidFor: format) else { throw WorkspaceError.encodingFailed }
        let out = try PropertyListSerialization.data(fromPropertyList: obj, format: format, options: 0)
        guard out.count <= 1_048_576 else { throw CocoaError(.fileWriteOutOfSpace) }
        try out.write(to: url, options: .atomic)
    }

    // MARK: - Native SQLite3 Browser

    static func sqliteTables(url: URL) -> SQLiteQueryResult {
        runSQLiteQuery(url: url, sql: "SELECT name FROM sqlite_master WHERE type IN ('table', 'view') ORDER BY name;")
    }

    static func runSQLiteQuery(url: URL, sql: String, maxRows: Int = 200) -> SQLiteQueryResult {
        func fail(_ text: String) -> SQLiteQueryResult { SQLiteQueryResult(columns: [], rows: [], error: text) }
        do {
            try requireRegularFile(url)
            for suffix in ["-wal", "-shm", "-journal"] {
                let sidecar = url.path + suffix
                guard (try? FileManager.default.destinationOfSymbolicLink(atPath: sidecar)) == nil else {
                    return fail("Database sidecars must not be symbolic links.")
                }
                if FileManager.default.fileExists(atPath: sidecar) {
                    try requireRegularFile(URL(fileURLWithPath: sidecar))
                }
            }
        } catch { return fail(error.localizedDescription) }
        guard !sql.utf8.contains(0), sql.utf8.count <= 16_384 else { return fail("SQL exceeds the input limit.") }
        var connection: OpaquePointer?
        let uri = url.absoluteString + "?mode=ro&immutable=1"
        let code = sqlite3_open_v2(uri, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_URI, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard code == SQLITE_OK, let db = connection else {
            return fail(connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open SQLite database.")
        }
        guard sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY; PRAGMA query_only=ON;",
                           nil, nil, nil) == SQLITE_OK else { return fail(String(cString: sqlite3_errmsg(db))) }
        sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 2_097_152)
        sqlite3_limit(db, SQLITE_LIMIT_COLUMN, 128)
        sqlite3_limit(db, SQLITE_LIMIT_SQL_LENGTH, 16_384)
        sqlite3_limit(db, SQLITE_LIMIT_LIKE_PATTERN_LENGTH, 512)
        sqlite3_busy_timeout(db, 250)
        guard sqlite3_set_authorizer(db, { _, action, _, argument, _, _ in
            switch action {
            case SQLITE_SELECT, SQLITE_READ, SQLITE_RECURSIVE: return SQLITE_OK
            case SQLITE_FUNCTION:
                let name = argument.map { String(cString: $0).lowercased() } ?? ""
                return ["load_extension", "readfile", "writefile", "fts3_tokenizer"].contains(name) ? SQLITE_DENY : SQLITE_OK
            default: return SQLITE_DENY
            }
        }, nil) == SQLITE_OK else { return fail("Could not restrict the SQLite connection.") }
        final class QueryDeadline {
            let end = ProcessInfo.processInfo.systemUptime + 1.5
        }
        let deadline = QueryDeadline()
        let context = Unmanaged.passUnretained(deadline).toOpaque()
        defer { sqlite3_progress_handler(db, 0, nil, nil); withExtendedLifetime(deadline) {} }
        sqlite3_progress_handler(db, 1_000, { pointer in
            guard let pointer else { return 1 }
            let deadline = Unmanaged<QueryDeadline>.fromOpaque(pointer).takeUnretainedValue()
            return Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline.end ? 1 : 0
        }, context)

        var statement: OpaquePointer?
        var extraSQL = false
        let prepare = sql.withCString { input in
            var tail: UnsafePointer<CChar>?
            let status = sqlite3_prepare_v3(db, input, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, &tail)
            if let tail { extraSQL = !String(cString: tail).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return status
        }
        defer { if let statement { sqlite3_finalize(statement) } }
        guard prepare == SQLITE_OK, let stmt = statement else { return fail(String(cString: sqlite3_errmsg(db))) }
        guard !extraSQL, sqlite3_stmt_readonly(stmt) != 0 else { return fail("Enter one read-only SELECT statement.") }

        let colCount = Int(sqlite3_column_count(stmt))
        var columns: [String] = []
        for i in 0..<colCount {
            if let namePtr = sqlite3_column_name(stmt, Int32(i)) {
                columns.append(String(cString: namePtr))
            } else {
                columns.append("col_\(i)")
            }
        }

        var rows: [[String]] = []
        while rows.count < min(200, max(0, maxRows)) {
            let status = sqlite3_step(stmt)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { return fail(String(cString: sqlite3_errmsg(db))) }
            var row: [String] = []
            for i in 0..<colCount {
                let colType = sqlite3_column_type(stmt, Int32(i))
                switch colType {
                case SQLITE_NULL:
                    row.append("NULL")
                case SQLITE_INTEGER:
                    row.append(String(sqlite3_column_int64(stmt, Int32(i))))
                case SQLITE_FLOAT:
                    row.append(String(sqlite3_column_double(stmt, Int32(i))))
                case SQLITE_BLOB:
                    let len = sqlite3_column_bytes(stmt, Int32(i))
                    row.append("<BLOB \(len) B>")
                default:
                    if let cstr = sqlite3_column_text(stmt, Int32(i)) {
                        let bytes = Int(sqlite3_column_bytes(stmt, Int32(i)))
                        let text = String(decoding: UnsafeBufferPointer(start: cstr, count: min(bytes, 512)), as: UTF8.self)
                        row.append(text + (bytes > 512 ? "…" : ""))
                    } else {
                        row.append("")
                    }
                }
            }
            rows.append(row)
        }

        return SQLiteQueryResult(columns: columns, rows: rows, error: nil)
    }

}
