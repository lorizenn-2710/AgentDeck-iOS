import Foundation

enum RemoteHostBridge {
    static let endpointPreference = "remoteBridgeEndpoint"
    static let keychainAccount = "remote.bridge.token"

    static func validEndpoint(_ text: String) -> URL? {
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              parts.host != nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        return parts.url
    }

    static func run(arguments: [String]) async -> (String, Bool) {
        guard !arguments.isEmpty else { return ("Usage: remote <command> [args…]", false) }
        let token = KeychainStore.shared.load(keychainAccount)
        guard let endpoint = validEndpoint(UserDefaults.standard.string(forKey: endpointPreference) ?? ""),
              !token.isEmpty else {
            return ("Set the HTTPS endpoint and token in System → Remote Host.", false)
        }
        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["argv": arguments])
            let (bytes, response) = try await URLSession.shared.bytes(for: request, delegate: PrivateHTTPSessionDelegate())
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else {
                return ("Remote host returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).", false)
            }
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 1_048_576 else { return ("Remote output exceeded 1 MiB.", false) }
                data.append(byte)
            }
            let output = try JSONDecoder().decode(Output.self, from: data)
            let text = [output.stdout, output.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
            return (text + (output.exitCode == 0 ? "" : "\nExit \(output.exitCode)"), output.exitCode == 0)
        } catch {
            return (Task.isCancelled ? "Interrupted" : error.localizedDescription, false)
        }
    }

    private struct Output: Decodable {
        let stdout: String
        let stderr: String
        let exitCode: Int
    }
}
