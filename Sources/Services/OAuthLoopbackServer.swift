import Foundation
import Network

// MARK: - Loopback callback listener

/// HTTP listener bound to loopback only. It accepts exactly one callback
/// request, validates `state`, replies with a small HTML page and resumes the
/// waiter. Used with `ASWebAuthenticationSession`, which keeps the app in the
/// foreground; Safari can also connect directly if the session cannot start.
final class LoopbackOAuthServer: @unchecked Sendable {
    private let path: String
    private let expectedState: String
    private let queue = DispatchQueue(label: "com.astrix.agentdeck.oauth.loopback")
    private var listener: NWListener?
    private var readyContinuation: CheckedContinuation<UInt16, Error>?
    private var codeContinuation: CheckedContinuation<String, Error>?
    private var pendingResult: Result<String, Error>?
    private var remainingPorts: [NWEndpoint.Port] = []
    private var closed = false

    init(path: String, expectedState: String) {
        self.path = path
        self.expectedState = expectedState
    }

    func start(preferredPort: UInt16?, fallbackPort: UInt16?) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.readyContinuation = continuation
                var ports: [NWEndpoint.Port] = []
                if let preferredPort, let port = NWEndpoint.Port(rawValue: preferredPort) {
                    ports.append(port)
                }
                if let fallbackPort, let port = NWEndpoint.Port(rawValue: fallbackPort) {
                    ports.append(port)
                }
                // OpenAI allow-lists 1455/1457; only use an ephemeral port after
                // those fail. Google accepts any loopback port.
                ports.append(.any)
                self.remainingPorts = ports
                self.openNextPort()
            }
        }
    }

    private func openNextPort() {
        guard !remainingPorts.isEmpty else {
            if let ready = readyContinuation {
                readyContinuation = nil
                ready.resume(throwing: OAuthError.sessionUnavailable)
            }
            return
        }
        let port = remainingPorts.removeFirst()
        if !openListener(port: port) { openNextPort() }
    }

    private func openListener(port: NWEndpoint.Port) -> Bool {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: parameters, on: port)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] state in
                self?.queue.async { self?.handle(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.start(queue: queue)
            return true
        } catch {
            return false
        }
    }

    private func handle(_ state: NWListener.State) {
        switch state {
        case .ready:
            let port = listener?.port?.rawValue ?? 0
            if let continuation = readyContinuation {
                readyContinuation = nil
                continuation.resume(returning: port)
            }
        case .failed(let error):
            // A busy 1455 (another Codex CLI is running) rotates to 1457 and
            // then to an ephemeral port.
            listener?.stateUpdateHandler = nil
            listener?.cancel()
            listener = nil
            if remainingPorts.isEmpty {
                fail(.failure(error))
            } else {
                openNextPort()
            }
        case .cancelled:
            if remainingPorts.isEmpty { fail(.failure(OAuthError.cancelled)) }
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let text = String(data: data, encoding: .utf8) else {
                self.respond(connection, status: "400 Bad Request", message: "Yêu cầu không hợp lệ.")
                self.fail(.failure(OAuthError.invalidCallback))
                return
            }
            let requestLine = text.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respond(connection, status: "400 Bad Request", message: "Yêu cầu không hợp lệ.")
                self.fail(.failure(OAuthError.invalidCallback))
                return
            }
            let target = String(parts[1])
            guard let components = URLComponents(string: "http://127.0.0.1" + target),
                  components.path == self.path else {
                self.respond(connection, status: "404 Not Found", message: "Không phải đường dẫn callback.")
                return
            }
            let items = components.queryItems ?? []
            if let error = items.first(where: { $0.name == "error" })?.value {
                let description = items.first(where: { $0.name == "error_description" })?.value ?? error
                self.respond(connection, status: "400 Bad Request", message: "Đăng nhập thất bại: \(description)")
                self.fail(.failure(OAuthError.providerError("\(error): \(description)")))
                return
            }
            guard items.first(where: { $0.name == "state" })?.value == self.expectedState else {
                self.respond(connection, status: "400 Bad Request", message: "Mã bảo vệ không khớp. Hãy thử lại.")
                self.fail(.failure(OAuthError.stateMismatch))
                return
            }
            guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                self.respond(connection, status: "400 Bad Request", message: "Thiếu mã uỷ quyền.")
                self.fail(.failure(OAuthError.invalidCallback))
                return
            }
            self.respond(connection, status: "200 OK", message: "Đăng nhập thành công. Bạn có thể đóng tab này và quay lại AgentDeck.")
            self.fail(.success("http://127.0.0.1:\(self.listener?.port?.rawValue ?? 0)\(target)"))
        }
    }

    private func respond(_ connection: NWConnection, status: String, message: String) {
        let escaped = message
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let html = """
        <!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>AgentDeck</title><style>body{font:17px -apple-system,sans-serif;background:#0b0d10;color:#f5f5f7;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;padding:24px}div{max-width:34rem;text-align:center}</style></head>
        <body><div><h1>AgentDeck</h1><p>\(escaped)</p></div></body></html>
        """
        let body = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    func waitForCode() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let pending = self.pendingResult {
                    continuation.resume(with: pending)
                    return
                }
                if self.closed {
                    continuation.resume(throwing: OAuthError.cancelled)
                    return
                }
                self.codeContinuation = continuation
            }
        }
    }

    private func fail(_ result: Result<String, Error>) {
        if pendingResult != nil { return }
        pendingResult = result
        if let continuation = codeContinuation {
            codeContinuation = nil
            continuation.resume(with: result)
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.closed = true
                self.listener?.cancel()
                self.listener = nil
                if self.pendingResult == nil {
                    self.fail(.failure(OAuthError.cancelled))
                }
                if let ready = self.readyContinuation {
                    self.readyContinuation = nil
                    ready.resume(throwing: OAuthError.cancelled)
                }
                continuation.resume()
            }
        }
    }
}
