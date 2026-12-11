import Foundation

/// Removes credentials before they are written to the audit log, the
/// diagnostics ring buffer or the exported ZIP. The app never needs the raw
/// value once a request has been sent, so masking is unconditional.
enum SecretRedactor {
    private static let patterns: [(NSRegularExpression, String)] = {
        let specs: [(String, String)] = [
            (#"sk-[A-Za-z0-9_-]{16,}"#, "[REDACTED_API_KEY]"),
            (#"AIza[0-9A-Za-z_-]{30,}"#, "[REDACTED_API_KEY]"),
            (#"GOCSPX-[A-Za-z0-9_-]{20,}"#, "[REDACTED_CLIENT_SECRET]"),
            (#"gh[pousr]_[A-Za-z0-9]{20,}"#, "[REDACTED_GITHUB_TOKEN]"),
            (#"(?i)bearer\s+[A-Za-z0-9._~+/=-]{16,}"#, "Bearer [REDACTED_TOKEN]"),
            (#"(?i)\"api[_-]?key\"\s*:\s*\"[^\"]+\""#, "\"api_key\":\"[REDACTED_API_KEY]\""),
            (#"(?i)\"access[_-]?token\"\s*:\s*\"[^\"]+\""#, "\"access_token\":\"[REDACTED_TOKEN]\"")
        ]
        return specs.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, replacement)
        }
    }()

    static func redact(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        for (regex, replacement) in patterns {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result, options: [], range: range, withTemplate: replacement
            )
        }
        return result
    }
}
