import Foundation

enum BoundedHTTP {
    enum Failure: LocalizedError {
        case invalidURL, invalidResponse, responseTooLarge(Int)

        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Enter a valid network URL without embedded credentials."
            case .invalidResponse: return "The server did not return HTTP."
            case .responseTooLarge(let limit): return "Response exceeded \(limit / 1_024) KiB."
            }
        }
    }

    static func url(_ input: String, schemes: Set<String>) -> URL? {
        guard let components = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(), schemes.contains(scheme),
              let host = components.host, !host.isEmpty, components.user == nil,
              components.password == nil, components.fragment == nil else { return nil }
        return components.url
    }

    static func load(_ request: URLRequest, limit: Int, deadline: TimeInterval = 30) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = request.timeoutInterval
        config.timeoutIntervalForResource = deadline
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: PrivateHTTPSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard response.expectedContentLength <= Int64(limit) else { throw Failure.responseTooLarge(limit) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < limit else { throw Failure.responseTooLarge(limit) }
            data.append(byte)
        }
        return (data, http)
    }
}
