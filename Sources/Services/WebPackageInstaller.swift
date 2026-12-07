import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum WebPackageInstaller {
    static func source(for spec: String) -> URL? {
        guard spec.utf8.count <= 512 else { return nil }
        let package = #"^(?:@[A-Za-z0-9_-][A-Za-z0-9._-]*/)?[A-Za-z0-9_-][A-Za-z0-9._-]*(?:@[A-Za-z0-9][A-Za-z0-9._+-]*)?(?:/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$"#
        guard spec.range(of: package, options: .regularExpression) == spec.startIndex..<spec.endIndex else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "cdn.jsdelivr.net"
        url.path = "/npm/" + spec
        return url.url
    }

    #if !os(Linux)
    static func install(spec: String, directory: String, workspace: WorkspaceStore) async throws -> String {
        guard let url = source(for: spec) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        _ = try workspace.resolveWorkspacePath(directory)
        let request = URLRequest(url: url, timeoutInterval: 15)
        let (data, response) = try await BoundedHTTP.load(request, limit: 2_097_152)
        guard (200...299).contains(response.statusCode) else { throw AgentStreamError.http(response.statusCode, nil) }
        guard let text = String(data: data, encoding: .utf8) else { throw WorkspaceError.encodingFailed }
        let name = spec.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "@", with: "-")
        let css = response.mimeType == "text/css"
        let ext = css ? ".css" : ".js"
        let stem = name.hasSuffix(ext) ? String(name.dropLast(ext.count)) : name
        let path = "\(directory.isEmpty ? "vendor" : directory)/\(stem)\(ext)"
        try Task.checkCancellation()
        try workspace.writeFile(path, content: text)
        return "Saved \(spec) to \(path) (\(data.count) bytes)."
    }
    #endif
}
