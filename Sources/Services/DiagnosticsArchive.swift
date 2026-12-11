import Foundation

/// Minimal ZIP writer (stored/uncompressed entries). Foundation has no archive
/// API that works in an app sandbox, and shelling out is impossible on iOS.
/// Stored entries are valid ZIP files readable by Finder, Windows and `unzip`.
enum ZipArchive {
    struct Entry {
        let path: String
        let data: Data
        let modified: Date
    }

    static func build(entries: [Entry]) throws -> Data {
        guard entries.count <= 10_000 else { throw ArchiveError.tooManyEntries }
        var output = Data()
        var central = Data()

        for entry in entries {
            let name = Data(entry.path.utf8)
            guard !name.isEmpty, name.count <= 4_096 else { throw ArchiveError.invalidName }
            let crc = crc32(entry.data)
            let offset = UInt32(output.count)
            let (time, date) = dosTimestamp(entry.modified)

            output.appendUInt32(0x0403_4b50)
            output.appendUInt16(20)
            output.appendUInt16(0x0800)          // UTF-8 names
            output.appendUInt16(0)               // stored
            output.appendUInt16(time)
            output.appendUInt16(date)
            output.appendUInt32(crc)
            output.appendUInt32(UInt32(entry.data.count))
            output.appendUInt32(UInt32(entry.data.count))
            output.appendUInt16(UInt16(name.count))
            output.appendUInt16(0)
            output.append(name)
            output.append(entry.data)

            central.appendUInt32(0x0201_4b50)
            central.appendUInt16(20)             // version made by
            central.appendUInt16(20)             // version needed
            central.appendUInt16(0x0800)
            central.appendUInt16(0)
            central.appendUInt16(time)
            central.appendUInt16(date)
            central.appendUInt32(crc)
            central.appendUInt32(UInt32(entry.data.count))
            central.appendUInt32(UInt32(entry.data.count))
            central.appendUInt16(UInt16(name.count))
            central.appendUInt16(0)              // extra
            central.appendUInt16(0)              // comment
            central.appendUInt16(0)              // disk
            central.appendUInt16(0)              // internal attrs
            central.appendUInt32(0)              // external attrs
            central.appendUInt32(offset)
            central.append(name)
        }

        let centralOffset = UInt32(output.count)
        output.append(central)
        output.appendUInt32(0x0605_4b50)
        output.appendUInt16(0)
        output.appendUInt16(0)
        output.appendUInt16(UInt16(entries.count))
        output.appendUInt16(UInt16(entries.count))
        output.appendUInt32(UInt32(central.count))
        output.appendUInt32(centralOffset)
        output.appendUInt16(0)
        return output
    }

    enum ArchiveError: LocalizedError {
        case tooManyEntries
        case invalidName
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .tooManyEntries: return "Too many diagnostic files for one archive."
            case .invalidName: return "A diagnostic file name is invalid."
            case .writeFailed: return "Cannot write the diagnostics archive."
            }
        }
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func dosTimestamp(_ date: Date) -> (UInt16, UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, parts.year ?? 1980))
        let month = max(1, min(12, parts.month ?? 1))
        let day = max(1, min(31, parts.day ?? 1))
        let hour = max(0, min(23, parts.hour ?? 0))
        let minute = max(0, min(59, parts.minute ?? 0))
        let second = max(0, min(59, parts.second ?? 0))
        let time = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (time, dosDate)
    }
}

extension JSONEncoder {
    /// Stable codec for diagnostic payloads exported from the app.
    static let agentDeck: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
}

private extension Data {    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
