import Foundation

struct MachOSummary: Sendable {
    let format: String
    let architectures: [String]
    let fileType: String
    let hasCodeSignature: Bool
    let dylibs: [String]
}

enum MachOInspector {
    static func inspect(_ file: FileHandle) throws -> MachOSummary? {
        let length = try file.seekToEnd()
        func read(_ offset: UInt64, _ count: Int) throws -> Data? {
            guard offset <= length, UInt64(count) <= length - offset else { return nil }
            if count == 0 { return Data() }
            try file.seek(toOffset: offset)
            let data = try file.read(upToCount: count)
            return data?.count == count ? data : nil
        }
        guard let prefix = try read(0, 8) else { return nil }
        let magic = number(prefix, 0, 4, little: false)
        var slices: [(offset: UInt64, size: UInt64, cpu: UInt64?)] = [(0, length, nil)]
        let fat = [0xcafebabe, 0xcafebabf, 0xbebafeca, 0xbfbafeca].contains(magic)
        if fat {
            let little = magic == 0xbebafeca || magic == 0xbfbafeca
            let wide = magic == 0xcafebabf || magic == 0xbfbafeca
            let count = Int(number(prefix, 4, 4, little: little))
            let stride = wide ? 32 : 20
            guard (1...32).contains(count), let table = try read(8, count * stride) else { return nil }
            let tableEnd = UInt64(8 + count * stride)
            slices = (0..<count).map { index in
                let base = index * stride
                let offset = number(table, base + 8, wide ? 8 : 4, little: little)
                let size = number(table, base + (wide ? 16 : 12), wide ? 8 : 4, little: little)
                return (offset, size, number(table, base, 4, little: little))
            }
            var previousEnd = tableEnd
            for slice in slices.sorted(by: { $0.offset < $1.offset }) {
                guard slice.offset >= previousEnd, slice.offset <= length, slice.size <= length - slice.offset,
                      slice.size >= 28 else { return nil }
                previousEnd = slice.offset + slice.size
            }
        }

        var architectures: [String] = []
        var fileTypes: [String] = []
        var dylibs = Set<String>()
        var signature = true
        var format = "Universal FAT Mach-O"
        for slice in slices {
            try Task.checkCancellation()
            guard slice.size >= 28, let header = try read(slice.offset, 28) else { return nil }
            let magic = number(header, 0, 4, little: false)
            let little = magic == 0xcffaedfe || magic == 0xcefaedfe
            let wide = magic == 0xcffaedfe || magic == 0xfeedfacf
            guard little || wide || magic == 0xfeedface else { return nil }
            let headerSize: UInt64 = wide ? 32 : 28
            let cpu = number(header, 4, 4, little: little)
            let count = Int(number(header, 16, 4, little: little))
            let size = Int(number(header, 20, 4, little: little))
            guard slice.cpu == nil || slice.cpu == cpu, slice.size >= headerSize,
                  UInt64(size) <= slice.size - headerSize, size <= 1_048_576, count <= size / 8,
                  let commands = try read(slice.offset + headerSize, size) else { return nil }
            if !fat { format = wide ? "64-bit Mach-O" : "32-bit Mach-O" }
            architectures.append(cpuName(cpu))
            fileTypes.append(fileType(number(header, 12, 4, little: little)))

            var offset = 0
            var sliceSigned = false
            for _ in 0..<count {
                guard commands.count - offset >= 8 else { return nil }
                let command = number(commands, offset, 4, little: little)
                let bytes = Int(number(commands, offset + 4, 4, little: little))
                guard bytes >= 8, bytes % (wide ? 8 : 4) == 0, bytes <= commands.count - offset else { return nil }
                switch command {
                case 0x1d:
                    guard bytes >= 16 else { return nil }
                    let signatureOffset = number(commands, offset + 8, 4, little: little)
                    let signatureSize = number(commands, offset + 12, 4, little: little)
                    guard signatureSize > 0, signatureOffset >= headerSize + UInt64(size),
                          signatureOffset <= slice.size, signatureSize <= slice.size - signatureOffset else { return nil }
                    sliceSigned = true
                case 0xc, 0x80000018, 0x8000001f, 0x80000023, 0x20:
                    guard bytes >= 24 else { return nil }
                    let name = Int(number(commands, offset + 8, 4, little: little))
                    guard name >= 24, name < bytes else { return nil }
                    let string = commands[(offset + name)..<(offset + bytes)]
                    guard let terminator = string.firstIndex(of: 0),
                          let path = String(data: string[..<terminator], encoding: .utf8), !path.isEmpty else { return nil }
                    dylibs.insert(path)
                default: break
                }
                offset += bytes
            }
            guard offset == commands.count else { return nil }
            signature = signature && sliceSigned
        }
        return MachOSummary(format: format, architectures: architectures,
                            fileType: Array(Set(fileTypes)).sorted().joined(separator: ", "),
                            hasCodeSignature: signature, dylibs: dylibs.sorted())
    }

    // Callers validate the complete enclosing header, table entry or command first.
    private static func number(_ data: Data, _ offset: Int, _ width: Int, little: Bool) -> UInt64 {
        var result: UInt64 = 0
        for index in 0..<width {
            result = (result << 8) | UInt64(data[offset + (little ? width - index - 1 : index)])
        }
        return result
    }

    private static func cpuName(_ cpu: UInt64) -> String {
        switch cpu {
        case 0x0100000c: return "arm64"
        case 0x01000007: return "x86_64"
        case 0x0000000c: return "arm"
        case 0x00000007: return "x86"
        default: return String(format: "0x%llX", cpu)
        }
    }

    private static func fileType(_ value: UInt64) -> String {
        switch value {
        case 1: return "MH_OBJECT"
        case 2: return "MH_EXECUTE"
        case 6: return "MH_DYLIB"
        case 8: return "MH_BUNDLE"
        default: return "Type(\(value))"
        }
    }
}
