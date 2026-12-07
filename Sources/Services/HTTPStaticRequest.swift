import Foundation

struct HTTPStaticRequest {
    static let headerLimit = 16_384
    static let headerEnd = Data([13, 10, 13, 10])
    let method: String
    let segments: [String]
    let hasTrailingSlash: Bool

    var path: String { "/" + segments.joined(separator: "/") }
    var encodedPath: String { "/" + segments.map(Self.encodeSegment).joined(separator: "/") }

    static func encodeSegment(_ segment: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    static func parse(_ header: Data, authorities: Set<String>) throws -> Self {
        guard let text = String(data: header, encoding: .utf8) else { throw Rejection.badRequest }
        var lines = text.components(separatedBy: "\r\n")[...]
        guard let line = lines.popFirst(), line.utf8.count <= 4_096 else { throw Rejection.badRequest }
        let words = line.split(separator: " ", omittingEmptySubsequences: false)
        guard words.count == 3, token(words[0]), ["HTTP/1.0", "HTTP/1.1"].contains(words[2]),
              words[1].hasPrefix("/"), !words[1].hasPrefix("//"), !words[1].contains("#"),
              words[1].utf8.allSatisfy({ (33...126).contains($0) }) else { throw Rejection.badRequest }

        var host: String?
        var hasLength = false
        for field in lines {
            guard let colon = field.firstIndex(of: ":"), token(field[..<colon]),
                  field.utf8.allSatisfy({ $0 == 9 || $0 >= 32 && $0 != 127 }) else { throw Rejection.badRequest }
            let name = field[..<colon].lowercased()
            let value = field[field.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch name {
            case "host":
                guard host == nil, !value.isEmpty else { throw Rejection.badRequest }
                host = value.lowercased()
            case "transfer-encoding", "expect": throw Rejection.badRequest
            case "content-length":
                guard !hasLength, value == "0" else { throw Rejection.badRequest }
                hasLength = true
            default: break
            }
        }
        if let host {
            guard authorities.contains(host) else { throw Rejection.forbidden }
        } else if words[2] == "HTTP/1.1" {
            throw Rejection.badRequest
        }
        guard words[0] == "GET" || words[0] == "HEAD" else { throw Rejection.method }
        let target = words[1].prefix { $0 != "?" }
        let segments = try target.split(separator: "/").map { raw -> String in
            guard let name = raw.removingPercentEncoding,
                  !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
                  name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else { throw Rejection.forbidden }
            return name
        }
        return Self(method: String(words[0]), segments: segments, hasTrailingSlash: target.hasSuffix("/"))
    }

    private static func token(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || "!#$%&'*+-.^_`|~".utf8.contains($0)
        }
    }

    enum Rejection: Int, Error {
        case badRequest = 400
        case forbidden = 403
        case method = 405
    }
}

struct HTTPHeaderReader {
    enum Result {
        case more, header(Data), reject(Int, headOnly: Bool), closed
    }

    private var buffered = Data()

    mutating func feed(_ data: Data?, complete: Bool) -> Result {
        if let data { buffered.append(data) }
        if let end = buffered.range(of: HTTPStaticRequest.headerEnd),
           end.upperBound <= HTTPStaticRequest.headerLimit {
            return .header(Data(buffered[..<end.lowerBound]))
        }
        let headOnly = buffered.starts(with: "HEAD ".utf8)
        if buffered.count >= HTTPStaticRequest.headerLimit { return .reject(431, headOnly: headOnly) }
        if complete { return buffered.isEmpty ? .closed : .reject(400, headOnly: headOnly) }
        return .more
    }
}
