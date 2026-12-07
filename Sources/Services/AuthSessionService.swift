import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

struct StoredOAuthTokens: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var scope: String?
}

@MainActor
final class AuthSessionService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var isAuthenticating = false
    @Published private(set) var lastStatus: String?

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
        lastStatus = "Cleared OAuth session for \(provider.name)."
    }

    func validBearerToken(for provider: ProviderConfig) async -> String? {
        guard let stored = loadTokens(for: provider), !stored.accessToken.isEmpty else { return nil }
        if let exp = stored.expiresAt, exp.timeIntervalSinceNow <= 90,
           let refresh = stored.refreshToken, !refresh.isEmpty,
           let oauth = provider.oauth, !oauth.clientID.isEmpty, !oauth.tokenURL.isEmpty {
            if let refreshed = try? await refreshAccessToken(refreshToken: refresh, oauth: oauth, account: tokenAccount(for: provider)) {
                return refreshed
            }
        }
        return stored.accessToken
    }

    func signInOAuth(provider: ProviderConfig) async throws -> String {
        guard let oauth = provider.oauth,
              !oauth.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let authBase = URL(string: oauth.authorizeURL),
              let redirectURL = URL(string: oauth.redirectURI),
              let callbackScheme = redirectURL.scheme, !callbackScheme.isEmpty else {
            throw NSError(
                domain: "AuthSessionService",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Set OAuth Client ID and valid redirect URI (e.g. agentdeck://oauth/google) first."]
            )
        }

        let verifier = randomURLSafe(byteCount: 32)
        let challengeData = Data(SHA256.hash(data: Data(verifier.utf8)))
        let challenge = base64URLEncoded(challengeData)
        let state = randomURLSafe(byteCount: 16)

        var components = URLComponents(url: authBase, resolvingAgainstBaseURL: false)
        var items = components?.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "client_id", value: oauth.clientID),
            URLQueryItem(name: "redirect_uri", value: oauth.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: oauth.scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ])
        components?.queryItems = items
        guard let authURL = components?.url else {
            throw NSError(domain: "AuthSessionService", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid OAuth authorize URL."])
        }

        isAuthenticating = true
        defer { isAuthenticating = false }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: callbackScheme) { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: NSError(domain: "AuthSessionService", code: 3, userInfo: [NSLocalizedDescriptionKey: "Empty OAuth callback."]))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            if !session.start() {
                continuation.resume(throwing: NSError(domain: "AuthSessionService", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unable to start ASWebAuthenticationSession."]))
            }
        }

        let callbackItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let err = callbackItems.first(where: { $0.name == "error" })?.value {
            throw NSError(domain: "AuthSessionService", code: 5, userInfo: [NSLocalizedDescriptionKey: "OAuth provider returned: \(err)"])
        }
        guard callbackItems.first(where: { $0.name == "state" })?.value == state,
              let code = callbackItems.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw NSError(domain: "AuthSessionService", code: 6, userInfo: [NSLocalizedDescriptionKey: "OAuth callback missing valid state or authorization code."])
        }

        let token = try await exchangeCode(code: code, verifier: verifier, oauth: oauth, account: tokenAccount(for: provider))
        lastStatus = "Signed in via OAuth for \(provider.name)."
        return token
    }

    func openAPIKeyPortal(for provider: ProviderConfig) async {
        let portalString: String
        switch provider.id {
        case "gemini": portalString = "https://aistudio.google.com/apikey"
        case "openai": portalString = "https://platform.openai.com/api-keys"
        case "openrouter": portalString = "https://openrouter.ai/keys"
        default: portalString = "https://platform.openai.com/api-keys"
        }
        guard let url = URL(string: portalString) else { return }
        await UIApplication.shared.open(url)
    }

    private func exchangeCode(code: String, verifier: String, oauth: OAuthConfig, account: String) async throws -> String {
        try await requestToken(
            params: [
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": oauth.redirectURI,
                "client_id": oauth.clientID,
                "code_verifier": verifier
            ],
            tokenURLString: oauth.tokenURL,
            account: account,
            fallbackRefresh: nil
        )
    }

    private func refreshAccessToken(refreshToken: String, oauth: OAuthConfig, account: String) async throws -> String {
        try await requestToken(
            params: [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": oauth.clientID
            ],
            tokenURLString: oauth.tokenURL,
            account: account,
            fallbackRefresh: refreshToken
        )
    }

    private func requestToken(params: [String: String], tokenURLString: String, account: String, fallbackRefresh: String?) async throws -> String {
        guard let url = BoundedHTTP.url(tokenURLString, schemes: ["https"]) else {
            throw BoundedHTTP.Failure.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoded = params.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(k)=\(v)"
        }.sorted().joined(separator: "&")
        request.httpBody = Data(encoded.utf8)

        let (data, http) = try await BoundedHTTP.load(request, limit: 256_000, deadline: 25)
        guard (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String, !access.isEmpty else {
            let preview = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw NSError(domain: "AuthSessionService", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Token exchange failed (\(http.statusCode)): \(preview)"])
        }

        let expiresIn = json["expires_in"] as? Double
        let stored = StoredOAuthTokens(
            accessToken: access,
            refreshToken: (json["refresh_token"] as? String) ?? fallbackRefresh,
            expiresAt: expiresIn.map { Date().addingTimeInterval($0) },
            scope: json["scope"] as? String
        )
        if let serialized = try? JSONEncoder().encode(stored),
           let raw = String(data: serialized, encoding: .utf8) {
            _ = KeychainStore.shared.save(raw, for: account)
        }
        return access
    }

    private func randomURLSafe(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URLEncoded(Data(bytes))
    }

    private func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
