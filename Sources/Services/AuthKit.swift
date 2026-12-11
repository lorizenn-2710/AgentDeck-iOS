import AuthenticationServices
import Combine
import CryptoKit
import Foundation
import Network
import UIKit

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
            do {
                let refreshed = try await refresh(provider: provider, stored: stored)
                return refreshed.accessToken
            } catch {
                lastError = "Phiên đăng nhập đã hết hạn và không làm mới được. Hãy đăng nhập lại trong Hệ thống."
                return nil
            }
        }
        return stored.accessToken
    }

    /// Forces a token refresh even when the stored expiry looks valid. Used
    /// after a 401 so a revoked/rotated token can recover without re-login.
    func forceRefresh(for provider: ProviderConfig) async -> String? {
        guard let stored = loadTokens(for: provider) else { return nil }
        guard let refreshed = try? await refresh(provider: provider, stored: stored) else { return nil }
        return refreshed.apiKey ?? refreshed.accessToken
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
            // Ollama/LM Studio on the LAN is commonly plain HTTP; every public
            // provider stays HTTPS-only.
            let schemes: Set<String> = provider.id == "ollama_lan" ? ["https", "http"] : ["https"]
            guard let url = BoundedHTTP.url(modelsURL, schemes: schemes) else {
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
            } else {
                throw OAuthError.tokenExchange("Tệp ChatGPT không có OPENAI_API_KEY hoặc id_token nên chưa tạo được khóa.")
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
