import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Network
import UIKit

// MARK: - Verified provider presets
//
// Every value below was read from the official CLI source, not guessed.
//
// OpenAI / ChatGPT:
//   openai/codex@a68d0012f437afaee6e69b76f502a746cb943a36
//   codex-rs/login/src/auth/manager.rs  (CLIENT_ID, REFRESH_TOKEN_URL)
//   codex-rs/login/src/server.rs        (authorize URL, scopes, extra params,
//                                        redirect 127.0.0.1:1455/auth/callback,
//                                        token-exchange grant for an API key)
//
// Google:
//   google-gemini/gemini-cli@3b93d2adadb078e516eb71c51b97d5150ff05c15
//   packages/core/src/code_assist/oauth2.ts (installed-app client id/secret,
//                                        cloud-platform scopes, loopback
//                                        http://127.0.0.1:<port>/oauth2callback,
//                                        access_type=offline)
//
// Both client IDs are public identifiers that ship inside the open-source CLIs.
// A provider can rotate or block them at any time; the API-key path stays the
// supported fallback and the UI says so.

struct OAuthPreset {
    let providerID: String
    let displayName: String
    let clientID: String
    /// Only used for clients that genuinely require one. Google's installed-app
    /// client requires a client_secret; it is not committed to this repo (GitHub
    /// secret scanning blocks it). CI injects GOOGLE_OAUTH_CLIENT_SECRET into
    /// Info.plist, or the user can store it in Keychain from the sheet.
    let clientSecretInfoKey: String?
    let clientSecretKeychainAccount: String?
    let authorizeURL: String
    let tokenURL: String
    let scopes: String
    let redirectPath: String
    let preferredPort: UInt16?
    let fallbackPort: UInt16?
    let extraAuthorizeParameters: [(String, String)]
    /// OpenAI returns an OAuth grant; a second token exchange converts the
    /// id_token into an `sk-...` API key that api.openai.com accepts.
    let exchangesAPIKey: Bool
    let source: String

    var clientSecret: String? {
        if let key = clientSecretInfoKey,
           let value = Bundle.main.object(forInfoDictionaryKey: key) as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.hasPrefix("$(") { return trimmed }
        }
        if let account = clientSecretKeychainAccount {
            let stored = KeychainStore.shared.load(account)
            if !stored.isEmpty { return stored }
        }
        return nil
    }

    var requiresClientSecret: Bool { clientSecretInfoKey != nil || clientSecretKeychainAccount != nil }
    var isConfigured: Bool { !requiresClientSecret || clientSecret != nil }
}

enum OAuthPresets {
    static let openAI = OAuthPreset(
        providerID: "openai",
        displayName: "ChatGPT (Codex)",
        clientID: "app_EMoamEEZ73f0CkXaXp7hrann",
        clientSecretInfoKey: nil,
        clientSecretKeychainAccount: nil,
        authorizeURL: "https://auth.openai.com/oauth/authorize",
        tokenURL: "https://auth.openai.com/oauth/token",
        scopes: "openid profile email offline_access api.connectors.read api.connectors.invoke",
        redirectPath: "/auth/callback",
        preferredPort: 1455,
        fallbackPort: 1457,
        extraAuthorizeParameters: [
            ("id_token_add_organizations", "true"),
            ("codex_cli_simplified_flow", "true"),
            ("originator", "codex_cli_rs"),
            ("prompt", "select_account")
        ],
        exchangesAPIKey: true,
        source: "openai/codex@a68d001:codex-rs/login/src/server.rs"
    )

    static let google = OAuthPreset(
        providerID: "gemini",
        displayName: "Google (Gemini Code Assist)",
        clientID: "681255809395-oo8ft2oprdrnp9e3aqf6av3hmdib135j.apps.googleusercontent.com",
        clientSecretInfoKey: "AgentDeckGoogleClientSecret",
        clientSecretKeychainAccount: "provider.gemini.oauth.clientSecret",
        authorizeURL: "https://accounts.google.com/o/oauth2/v2/auth",
        tokenURL: "https://oauth2.googleapis.com/token",
        scopes: "https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile",
        redirectPath: "/oauth2callback",
        preferredPort: nil,
        fallbackPort: nil,
        extraAuthorizeParameters: [
            ("access_type", "offline"),
            ("prompt", "consent")
        ],
        exchangesAPIKey: false,
        source: "google-gemini/gemini-cli@3b93d2a:packages/core/src/code_assist/oauth2.ts"
    )

    static func preset(for providerID: String) -> OAuthPreset? {
        switch providerID {
        case "openai": return OAuthPresets.openAI
        case "gemini": return OAuthPresets.google
        default: return nil
        }
    }
}

// MARK: - Errors

enum OAuthError: LocalizedError {
    case noPreset(String)
    case invalidCallback
    case stateMismatch
    case providerError(String)
    case cancelled
    case timedOut
    case sessionUnavailable
    case tokenExchange(String)
    case missingIDToken
    case keychainWrite
    case missingClientSecret(String)

    var errorDescription: String? {
        switch self {
        case .noPreset(let name):
            return "\(name) chưa có luồng đăng nhập dựng sẵn. Hãy dùng API Key hoặc nhập token từ PC."
        case .invalidCallback:
            return "Máy chủ callback trả về URL không hợp lệ."
        case .stateMismatch:
            return "Phản hồi OAuth không khớp mã bảo vệ (state). Đã hủy để tránh tấn công CSRF; hãy thử lại."
        case .providerError(let detail):
            return "Nhà cung cấp từ chối đăng nhập: \(detail)"
        case .cancelled:
            return "Bạn đã hủy đăng nhập hoặc cửa sổ đăng nhập bị đóng."
        case .timedOut:
            return "Đăng nhập quá 3 phút không hoàn tất. Kiểm tra mạng rồi thử lại."
        case .sessionUnavailable:
            return "Không mở được cửa sổ đăng nhập trong app."
        case .tokenExchange(let detail):
            return "Đổi mã lấy token thất bại: \(detail)"
        case .missingIDToken:
            return "Nhà cung cấp không trả về id_token nên chưa thể tạo API key."
        case .keychainWrite:
            return "Không ghi được token vào Keychain."
        case .missingClientSecret(let name):
            return "\(name) yêu cầu client_secret của ứng dụng installed-app. Bản build này chưa nhúng GOOGLE_OAUTH_CLIENT_SECRET; hãy dùng API key Google AI Studio hoặc thêm secret vào CI."
        }
    }
}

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
        let html = """
        <!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>AgentDeck</title><style>body{font:17px -apple-system,sans-serif;background:#0b0d10;color:#f5f5f7;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;padding:24px}div{max-width:34rem;text-align:center}</style></head>
        <body><div><h1>AgentDeck</h1><p>\(message)</p></div></body></html>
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

// MARK: - Connection probe

struct AuthConnectionProbe {
    let succeeded: Bool
    let message: String
    let models: [String]
}

struct StoredOAuthTokens: Codable {
    var accessToken: String
    var refreshToken: String? = nil
    var idToken: String? = nil
    var expiresAt: Date? = nil
    var scope: String? = nil
    var apiKey: String? = nil
}

// MARK: - AuthKit

@MainActor
final class AuthKit: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var isAuthenticating = false
    @Published private(set) var lastStatus: String?
    @Published private(set) var lastError: String?

    private var activeSession: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.first?.windows.first
            ?? ASPresentationAnchor()
    }

    private func tokenAccount(for provider: ProviderConfig) -> String {
        "\(provider.apiKeyKeychainID).oauth"
    }

    func loadTokens(for provider: ProviderConfig) -> StoredOAuthTokens? {
        let raw = KeychainStore.shared.load(tokenAccount(for: provider))
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StoredOAuthTokens.self, from: data)
    }

    func hasOAuthToken(for provider: ProviderConfig) -> Bool {
        guard let stored = loadTokens(for: provider) else { return false }
        return !stored.accessToken.isEmpty
    }

    func clearOAuthTokens(for provider: ProviderConfig) {
        KeychainStore.shared.delete(tokenAccount(for: provider))
        KeychainStore.shared.delete(provider.apiKeyKeychainID)
        lastStatus = "Đã xóa phiên đăng nhập của \(provider.name)."
        lastError = nil
    }

    /// Providers that can start a built-in sign-in flow.
    func preset(for provider: ProviderConfig) -> OAuthPreset? {
        OAuthPresets.preset(for: provider.id)
    }

    /// Returns a bearer token for providers whose API accepts the OAuth access
    /// token directly (Gemini). OpenAI uses the exchanged `sk-` API key, which
    /// AgentRuntime reads from the provider keychain entry.
    func validBearerToken(for provider: ProviderConfig) async -> String? {
        guard provider.id != "openai" else { return nil }
        guard let stored = loadTokens(for: provider), !stored.accessToken.isEmpty else { return nil }
        if let expires = stored.expiresAt, expires.timeIntervalSinceNow <= 120 {
            if let refreshed = try? await refresh(provider: provider, stored: stored) {
                return refreshed.accessToken
            }
        }
        return stored.accessToken
    }

    // MARK: Sign in

    func signIn(provider: ProviderConfig) async throws -> StoredOAuthTokens {
        if let preset = OAuthPresets.preset(for: provider.id) {
            return try await signIn(preset: preset, provider: provider)
        }
        if let oauth = provider.oauth {
            _ = try await signInOAuth(provider: provider, config: oauth)
            return loadTokens(for: provider) ?? StoredOAuthTokens(accessToken: "")
        }
        throw OAuthError.noPreset(provider.name)
    }

    private func signIn(preset: OAuthPreset, provider: ProviderConfig) async throws -> StoredOAuthTokens {
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        guard preset.isConfigured else {
            let error = OAuthError.missingClientSecret(preset.displayName)
            lastError = error.errorDescription
            lastStatus = error.errorDescription
            throw error
        }

        let verifier = Self.randomURLSafe(byteCount: 32)
        let challenge = Self.base64URLEncoded(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomURLSafe(byteCount: 16)
        let server = LoopbackOAuthServer(path: preset.redirectPath, expectedState: state)

        do {
            let port = try await server.start(preferredPort: preset.preferredPort, fallbackPort: preset.fallbackPort)
            let redirectURI = "http://127.0.0.1:\(port)\(preset.redirectPath)"
            let authURL = try buildAuthorizeURL(
                preset: preset,
                redirectURI: redirectURI,
                challenge: challenge,
                state: state
            )
            let callback = try await awaitCallback(authURL: authURL, server: server, state: state)
            guard let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                throw OAuthError.stateMismatch
            }
            var tokens = try await exchangeCode(
                code: code,
                verifier: verifier,
                redirectURI: redirectURI,
                preset: preset
            )
            if preset.exchangesAPIKey {
                guard let idToken = tokens.idToken, !idToken.isEmpty else { throw OAuthError.missingIDToken }
                let apiKey = try await exchangeAPIKey(idToken: idToken, preset: preset)
                tokens.apiKey = apiKey
                guard KeychainStore.shared.save(apiKey, for: provider.apiKeyKeychainID) else {
                    throw OAuthError.keychainWrite
                }
            }
            try save(tokens, for: provider)
            lastStatus = "Đã đăng nhập \(preset.displayName)."
            lastError = nil
            return tokens
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastError = message
            lastStatus = message
            throw error
        }
    }

    private func buildAuthorizeURL(
        preset: OAuthPreset,
        redirectURI: String,
        challenge: String,
        state: String
    ) throws -> URL {
        guard var components = URLComponents(string: preset.authorizeURL) else {
            throw OAuthError.providerError("authorize URL không hợp lệ")
        }
        var items = [
            URLQueryItem(name: "client_id", value: preset.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: preset.scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        for (name, value) in preset.extraAuthorizeParameters {
            items.removeAll { $0.name == name }
            items.append(URLQueryItem(name: name, value: value))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw OAuthError.providerError("authorize URL không hợp lệ")
        }
        return url
    }

    /// Races the in-app browser session against the loopback listener. Some iOS
    /// builds intercept the `http` callback in the session; others hand it to
    /// the listener. Either path produces the same validated callback URL.
    private func awaitCallback(authURL: URL, server: LoopbackOAuthServer, state: String) async throws -> URL {
        do {
            let url = try await withThrowingTaskGroup(of: Result<URL, Error>.self) { group -> URL in
                group.addTask {
                    do {
                        let raw = try await server.waitForCode()
                        guard let url = URL(string: raw) else { throw OAuthError.invalidCallback }
                        return .success(url)
                    } catch {
                        return .failure(error)
                    }
                }
                group.addTask { @MainActor [weak self] in
                    guard let self else { return .failure(OAuthError.cancelled) }
                    do {
                        let url = try await self.presentWebSession(url: authURL)
                        return .success(url)
                    } catch {
                        return .failure(error)
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(180))
                    return .failure(OAuthError.timedOut)
                }

                var lastFailure: Error = OAuthError.cancelled
                while let outcome = try await group.next() {
                    switch outcome {
                    case .success(let url):
                        group.cancelAll()
                        return url
                    case .failure(let error):
                        lastFailure = error
                        if let oauthError = error as? OAuthError,
                           case .sessionUnavailable = oauthError {
                            continue
                        }
                        group.cancelAll()
                        throw error
                    }
                }
                throw lastFailure
            }
            await server.stop()
            activeSession?.cancel()
            activeSession = nil
            return url
        } catch {
            await server.stop()
            activeSession?.cancel()
            activeSession = nil
            throw error
        }
    }

    private func presentWebSession(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "http") { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(throwing: OAuthError.cancelled)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            if !session.start() {
                // Keep the loopback listener alive: Safari can still deliver the
                // redirect while the app stays in the foreground.
                UIApplication.shared.open(url)
                continuation.resume(throwing: OAuthError.sessionUnavailable)
            }
        }
    }

    // MARK: Token endpoints

    private func exchangeCode(
        code: String,
        verifier: String,
        redirectURI: String,
        preset: OAuthPreset
    ) async throws -> StoredOAuthTokens {
        var form = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": preset.clientID,
            "code_verifier": verifier
        ]
        if let secret = preset.clientSecret { form["client_secret"] = secret }
        let json = try await postForm(form, to: preset.tokenURL)
        return try tokens(from: json)
    }

    private func exchangeAPIKey(idToken: String, preset: OAuthPreset) async throws -> String {
        let json = try await postForm([
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
            "client_id": preset.clientID,
            "requested_token": "openai-api-key",
            "subject_token": idToken,
            "subject_token_type": "urn:ietf:params:oauth:token-type:id_token"
        ], to: preset.tokenURL)
        guard let key = json["access_token"] as? String, !key.isEmpty else {
            throw OAuthError.tokenExchange("Không nhận được API key từ ChatGPT.")
        }
        return key
    }

    private func refresh(provider: ProviderConfig, stored: StoredOAuthTokens) async throws -> StoredOAuthTokens {
        guard let preset = OAuthPresets.preset(for: provider.id) else {
            throw OAuthError.noPreset(provider.name)
        }
        guard let refreshToken = stored.refreshToken, !refreshToken.isEmpty else {
            throw OAuthError.tokenExchange("Không có refresh token; hãy đăng nhập lại.")
        }
        var form = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": preset.clientID
        ]
        if let secret = preset.clientSecret { form["client_secret"] = secret }
        let json = try await postForm(form, to: preset.tokenURL)
        var tokens = try tokens(from: json)
        if tokens.refreshToken == nil { tokens.refreshToken = refreshToken }
        if preset.exchangesAPIKey, let idToken = tokens.idToken {
            let apiKey = try await exchangeAPIKey(idToken: idToken, preset: preset)
            tokens.apiKey = apiKey
            _ = KeychainStore.shared.save(apiKey, for: provider.apiKeyKeychainID)
        }
        try save(tokens, for: provider)
        return tokens
    }

    private func tokens(from json: [String: Any]) throws -> StoredOAuthTokens {
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            let detail = json["error_description"] as? String
                ?? json["error"] as? String
                ?? "phản hồi thiếu access_token"
            throw OAuthError.tokenExchange(detail)
        }
        let expires = (json["expires_in"] as? Double) ?? (json["expires_in"] as? Int).map(Double.init)
        return StoredOAuthTokens(
            accessToken: access,
            refreshToken: json["refresh_token"] as? String,
            idToken: json["id_token"] as? String,
            expiresAt: expires.map { Date().addingTimeInterval($0) },
            scope: json["scope"] as? String
        )
    }

    private func postForm(_ fields: [String: String], to urlString: String) async throws -> [String: Any] {
        guard let url = BoundedHTTP.url(urlString, schemes: ["https"]) else {
            throw OAuthError.tokenExchange("token URL không hợp lệ")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.formEncode(fields).utf8)
        let (data, http) = try await BoundedHTTP.load(request, limit: 512_000, deadline: 30)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200...299).contains(http.statusCode) else {
            let detail = (json["error_description"] as? String)
                ?? (json["error"] as? String)
                ?? String(data: data.prefix(300), encoding: .utf8)
                ?? "HTTP \(http.statusCode)"
            throw OAuthError.tokenExchange("HTTP \(http.statusCode): \(detail)")
        }
        return json
    }

    private func save(_ tokens: StoredOAuthTokens, for provider: ProviderConfig) throws {
        guard let data = try? JSONEncoder().encode(tokens),
              let raw = String(data: data, encoding: .utf8),
              KeychainStore.shared.save(raw, for: tokenAccount(for: provider)) else {
            throw OAuthError.keychainWrite
        }
    }

    // MARK: Connection test

    func testConnection(provider: ProviderConfig) async -> AuthConnectionProbe {
        do {
            var key = KeychainStore.shared.load(provider.apiKeyKeychainID)
            if provider.id == "gemini", key.isEmpty {
                key = await validBearerToken(for: provider) ?? ""
            } else if let stored = loadTokens(for: provider), stored.expiresAt.map({ $0.timeIntervalSinceNow <= 120 }) == true {
                if let refreshed = try? await refresh(provider: provider, stored: stored), let apiKey = refreshed.apiKey {
                    key = apiKey
                }
            }
            guard !key.isEmpty else {
                return AuthConnectionProbe(
                    succeeded: false,
                    message: provider.resolvedAuthMode == .oauthPKCE
                        ? "Chưa có token. Hãy đăng nhập hoặc nhập API key."
                        : "Chưa có API key. Hãy dán key hoặc đăng nhập.",
                    models: []
                )
            }

            let base = provider.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let modelsURL: String
            if provider.kind == .geminiNative {
                modelsURL = base + "/models"
            } else {
                modelsURL = base + "/models"
            }
            guard let url = BoundedHTTP.url(modelsURL, schemes: ["https"]) else {
                return AuthConnectionProbe(succeeded: false, message: "Base URL không hợp lệ: \(provider.baseURL)", models: [])
            }
            var request = URLRequest(url: url, timeoutInterval: 20)
            if provider.kind == .geminiNative {
                if provider.resolvedAuthMode == .oauthPKCE {
                    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
                } else {
                    request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
                }
            } else {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            for (name, value) in provider.extraHeaders {
                request.setValue(value, forHTTPHeaderField: name)
            }
            let (data, http) = try await BoundedHTTP.load(request, limit: 1_024_000, deadline: 25)
            guard (200...299).contains(http.statusCode) else {
                let detail = Self.serverMessage(from: data) ?? "HTTP \(http.statusCode)"
                return AuthConnectionProbe(succeeded: false, message: "Máy chủ trả về \(http.statusCode): \(detail)", models: [])
            }
            let models = Self.parseModelIDs(data)
            return AuthConnectionProbe(
                succeeded: true,
                message: models.isEmpty ? "Kết nối thành công." : "Kết nối thành công, \(models.count) model khả dụng.",
                models: models
            )
        } catch {
            return AuthConnectionProbe(succeeded: false, message: error.localizedDescription, models: [])
        }
    }

    // MARK: Import from a PC login

    /// Accepts `~/.codex/auth.json` (tokens object, optional OPENAI_API_KEY) and
    /// `~/.gemini/oauth_creds.json` (access_token/refresh_token/expiry_date).
    func importCredentialJSON(_ data: Data, provider: ProviderConfig) async throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], !object.isEmpty else {
            throw OAuthError.tokenExchange("Tệp JSON không hợp lệ.")
        }
        var access = ""
        var refresh: String?
        var idToken: String?
        var expires: Date?
        var apiKey: String?

        if let tokens = object["tokens"] as? [String: Any] {
            access = (tokens["access_token"] as? String) ?? ""
            refresh = tokens["refresh_token"] as? String
            idToken = tokens["id_token"] as? String
            apiKey = object["OPENAI_API_KEY"] as? String
        } else {
            access = (object["access_token"] as? String) ?? ""
            refresh = object["refresh_token"] as? String
            idToken = object["id_token"] as? String
            if let millis = object["expiry_date"] as? Double {
                expires = Date(timeIntervalSince1970: millis / 1000)
            }
        }
        guard !access.isEmpty || apiKey != nil else {
            throw OAuthError.tokenExchange("Không tìm thấy access_token hoặc API key trong tệp.")
        }

        if provider.id == "openai" {
            if let apiKey, !apiKey.isEmpty {
                guard KeychainStore.shared.save(apiKey, for: provider.apiKeyKeychainID) else { throw OAuthError.keychainWrite }
            } else if let idToken, !idToken.isEmpty {
                let key = try await exchangeAPIKey(idToken: idToken, preset: OAuthPresets.openAI)
                guard KeychainStore.shared.save(key, for: provider.apiKeyKeychainID) else { throw OAuthError.keychainWrite }
                apiKey = key
            }
        }
        let stored = StoredOAuthTokens(
            accessToken: access,
            refreshToken: refresh,
            idToken: idToken,
            expiresAt: expires,
            scope: nil,
            apiKey: apiKey
        )
        try save(stored, for: provider)
        lastStatus = "Đã nhập phiên đăng nhập \(provider.name) từ máy tính."
        lastError = nil
        return lastStatus ?? ""
    }

    // MARK: Legacy custom OAuth (user-provided client ID + custom scheme)

    @discardableResult
    func signInOAuth(provider: ProviderConfig, config: OAuthConfig? = nil) async throws -> String {
        guard let oauth = config ?? provider.oauth,
              !oauth.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let authBase = URL(string: oauth.authorizeURL),
              let redirectURL = URL(string: oauth.redirectURI),
              let callbackScheme = redirectURL.scheme, !callbackScheme.isEmpty else {
            throw OAuthError.noPreset(provider.name)
        }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let verifier = Self.randomURLSafe(byteCount: 32)
        let challenge = Self.base64URLEncoded(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomURLSafe(byteCount: 16)
        guard var components = URLComponents(url: authBase, resolvingAgainstBaseURL: false) else {
            throw OAuthError.providerError("authorize URL không hợp lệ")
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: oauth.clientID),
            URLQueryItem(name: "redirect_uri", value: oauth.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: oauth.scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state)
        ]
        guard let authURL = components.url else {
            throw OAuthError.providerError("authorize URL không hợp lệ")
        }
        let callback = try await presentCustomScheme(url: authURL, scheme: callbackScheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            throw OAuthError.providerError(error)
        }
        guard items.first(where: { $0.name == "state" })?.value == state,
              let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw OAuthError.stateMismatch
        }

        var form = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": oauth.redirectURI,
            "client_id": oauth.clientID,
            "code_verifier": verifier
        ]
        if let preset = OAuthPresets.preset(for: provider.id), let secret = preset.clientSecret {
            form["client_secret"] = secret
        }
        let json = try await postForm(form, to: oauth.tokenURL)
        var tokens = try tokens(from: json)
        if provider.id == "openai", let idToken = tokens.idToken {
            tokens.apiKey = try await exchangeAPIKey(idToken: idToken, preset: OAuthPresets.openAI)
            _ = KeychainStore.shared.save(tokens.apiKey ?? "", for: provider.apiKeyKeychainID)
        }
        try save(tokens, for: provider)
        lastStatus = "Đã đăng nhập \(provider.name) qua OAuth."
        return tokens.accessToken
    }

    private func presentCustomScheme(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(throwing: OAuthError.cancelled)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            if !session.start() {
                continuation.resume(throwing: OAuthError.sessionUnavailable)
            }
        }
    }

    func openAPIKeyPortal(for provider: ProviderConfig) async {
        let portal: String
        switch provider.id {
        case "gemini": portal = "https://aistudio.google.com/apikey"
        case "openai": portal = "https://platform.openai.com/api-keys"
        case "openrouter": portal = "https://openrouter.ai/keys"
        case "deepseek": portal = "https://platform.deepseek.com/api_keys"
        case "groq": portal = "https://console.groq.com/keys"
        case "xai": portal = "https://console.x.ai"
        case "mistral": portal = "https://console.mistral.ai/api-keys"
        case "anthropic": portal = "https://console.anthropic.com/settings/keys"
        default: portal = "https://platform.openai.com/api-keys"
        }
        guard let url = URL(string: portal) else { return }
        await UIApplication.shared.open(url)
    }

    // MARK: Helpers

    private static func formEncode(_ fields: [String: String]) -> String {
        fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.sorted().joined(separator: "&")
    }

    private static func randomURLSafe(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncoded(Data(bytes))
    }

    private static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func serverMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(220), encoding: .utf8)
        }
        if let error = object["error"] as? [String: Any] {
            return (error["message"] as? String) ?? (error["status"] as? String)
        }
        if let error = object["error"] as? String { return error }
        return nil
    }

    private static func parseModelIDs(_ data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        if let items = object["data"] as? [[String: Any]] {
            return items.compactMap { $0["id"] as? String }.sorted()
        }
        if let items = object["models"] as? [[String: Any]] {
            return items.compactMap { item in
                (item["name"] as? String)?.replacingOccurrences(of: "models/", with: "")
            }.sorted()
        }
        return []
    }
}

/// Existing call sites use this name; the implementation is now AuthKit.
typealias AuthSessionService = AuthKit
