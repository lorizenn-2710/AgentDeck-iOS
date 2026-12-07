import Foundation
import CryptoKit

struct HexPageResult: Sendable {
    let offset: UInt64
    let totalSize: UInt64
    let lines: [String]
}

enum FileInspectorService {
    // MARK: - Paginated Hex Dump

    static func hexDump(url: URL, offset: UInt64, length: Int = 2048) throws -> HexPageResult {
        try WorkspaceStore.requireRegularFile(url)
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
        try WorkspaceStore.requireRegularFile(url)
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
        guard (try? WorkspaceStore.requireRegularFile(url)) != nil, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? MachOInspector.inspect(handle)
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
                let tables = SQLiteInspector.tables(url: url)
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
        try WorkspaceStore.requireRegularFile(url)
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
        try WorkspaceStore.requireRegularFile(url)
        guard format == .xml || format == .binary else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        guard xml.utf8.count <= 2_097_152 else { throw CocoaError(.fileWriteOutOfSpace) }
        let obj = try PropertyListSerialization.propertyList(from: Data(xml.utf8), options: [], format: nil)
        guard PropertyListSerialization.propertyList(obj, isValidFor: format) else { throw WorkspaceError.encodingFailed }
        let out = try PropertyListSerialization.data(fromPropertyList: obj, format: format, options: 0)
        guard out.count <= 1_048_576 else { throw CocoaError(.fileWriteOutOfSpace) }
        try out.write(to: url, options: .atomic)
    }

}
