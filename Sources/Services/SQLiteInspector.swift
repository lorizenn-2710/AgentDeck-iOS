import Foundation
import SQLite3
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct SQLiteQueryResult: Sendable {
    let columns: [String]
    let rows: [[String]]
    let error: String?
}

enum SQLiteInspector {
    static func tables(url: URL) -> SQLiteQueryResult {
        query(url: url, sql: "SELECT name FROM sqlite_master WHERE type IN ('table', 'view') ORDER BY name;")
    }

    static func query(url: URL, sql: String, maxRows: Int = 200) -> SQLiteQueryResult {
        func fail(_ text: String) -> SQLiteQueryResult { SQLiteQueryResult(columns: [], rows: [], error: text) }
        guard !sql.utf8.contains(0), sql.utf8.count <= 16_384 else { return fail("SQL exceeds the input limit.") }
        let database: URL
        var scratch: URL?
        defer { if let scratch { try? FileManager.default.removeItem(at: scratch) } }
        do {
            try WorkspaceStore.requireRegularFile(url)
            let manager = FileManager.default
            let canonical = try physicalFileURL(url)
            for suffix in ["-wal", "-shm", "-journal"] {
                let path = canonical.path + suffix
                guard (try? manager.destinationOfSymbolicLink(atPath: path)) == nil else {
                    return fail("Database sidecars must not be symbolic links.")
                }
                if manager.fileExists(atPath: path) { try WorkspaceStore.requireRegularFile(URL(fileURLWithPath: path)) }
            }
            let wal = URL(fileURLWithPath: canonical.path + "-wal")
            let journal = URL(fileURLWithPath: canonical.path + "-journal")
            if (try? metadata(journal).size) ?? 0 > 0 {
                return fail("Close the database writer or export a clean SQLite snapshot.")
            }
            if let walBefore = try? metadata(wal), walBefore.size > 0 {
                let dbBefore = try metadata(canonical)
                guard dbBefore.size <= 128 * 1_024 * 1_024, walBefore.size <= 32 * 1_024 * 1_024 else {
                    return fail("The database and WAL exceed the snapshot size limits.")
                }
                let directory = manager.temporaryDirectory.resolvingSymlinksInPath()
                    .appendingPathComponent("sqlite-inspector-" + UUID().uuidString, isDirectory: true)
                try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
                scratch = directory
                database = directory.appendingPathComponent("view.sqlite")
                let walCopy = directory.appendingPathComponent("view.sqlite-wal")
                try manager.copyItem(at: canonical, to: database)
                try manager.copyItem(at: wal, to: walCopy)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: database.path)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: walCopy.path)
                try Task.checkCancellation()
                guard try dbBefore == metadata(canonical), try walBefore == metadata(wal) else {
                    return fail("The database changed during snapshot. Export a stable copy and try again.")
                }
            } else {
                database = canonical
            }
        } catch { return fail(error.localizedDescription) }
        var connection: OpaquePointer?
        // Immutable mode skips WAL replay. For a private disposable WAL snapshot in 0700 temp storage,
        // open read-write briefly so Apple libsqlite3 can create -shm, replay -wal, and checkpoint before
        // locking the connection with PRAGMA query_only=ON.
        let uri: String
        let openFlags: Int32
        do {
            // Foundation URL normalization can leave /var symlinked on Apple platforms.
            // SQLite's NOFOLLOW checks every component, so use the physical absolute
            // path after validating the selected file and its companions.
            let physical = try physicalFileURL(database)
            if scratch != nil {
                uri = physical.absoluteString + "?mode=rw"
                openFlags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_URI
            } else {
                uri = physical.absoluteString + "?mode=ro&immutable=1"
                openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_URI
            }
        } catch { return fail(error.localizedDescription) }
        let code = sqlite3_open_v2(uri, &connection, openFlags, nil)
        defer { if let connection { sqlite3_close(connection) } }
        guard code == SQLITE_OK, let db = connection else {
            return fail(connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open SQLite database.")
        }
        guard sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY;",
                           nil, nil, nil) == SQLITE_OK else { return fail(String(cString: sqlite3_errmsg(db))) }
        if scratch != nil {
            guard sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil) == SQLITE_OK else {
                return fail(String(cString: sqlite3_errmsg(db)))
            }
        }
        guard sqlite3_exec(db, "PRAGMA query_only=ON;",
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

    private static func physicalFileURL(_ url: URL) throws -> URL {
        try WorkspaceStore.requireRegularFile(url)
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let resolved = path.withUnsafeMutableBufferPointer { buffer -> String? in
            guard let address = buffer.baseAddress, realpath(url.path, address) != nil else { return nil }
            return String(cString: address)
        }
        let source = url.path
        #if canImport(Darwin)
        let systemAlias = source.hasPrefix("/var/") || source.hasPrefix("/tmp/")
        #else
        let systemAlias = false
        #endif
        guard let resolved, resolved == source || (systemAlias && resolved == "/private" + source) else {
            throw WorkspaceError.invalidPath
        }
        return URL(fileURLWithPath: resolved)
    }

    private static func metadata(_ url: URL) throws -> (size: Int, time: Date, inode: UInt64) {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int,
              let date = attributes[.modificationDate] as? Date,
              let inode = attributes[.systemFileNumber] as? UInt64 else { throw WorkspaceError.invalidPath }
        return (size, date, inode)
    }

}
