import Foundation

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
//   packages/core/src/code_assist/oauth2.ts (installed-app client id,
//                                        cloud-platform scopes, loopback
//                                        http://127.0.0.1:<port>/oauth2callback,
//                                        access_type=offline). Google requires a
//                                        client_secret; it is injected at build
//                                        time, never committed here.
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
