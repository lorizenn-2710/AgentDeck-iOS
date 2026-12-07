import Foundation

struct WebSearchResult: Codable, Identifiable, Equatable {
    var id: String { url }
    let title: String
    let url: String
    let snippet: String
}

struct WebPageSnapshot: Codable, Equatable {
    let url: String
    let title: String
    let text: String
    let links: [String]
}

enum WebSearchParser {
    static func normalizeInputToURL(_ raw: String, searchEngine: String = "duckduckgo") -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("https://") || lowered.hasPrefix("http://") {
            return URL(string: trimmed)
        }
        let looksLikeDomain = !trimmed.contains(" ") && trimmed.contains(".") && !trimmed.hasPrefix(".") && !trimmed.hasSuffix(".")
        if looksLikeDomain, let direct = URL(string: "https://" + trimmed), direct.host != nil {
            return direct
        }
        let encodedQuery = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        if searchEngine == "google" {
            return URL(string: "https://www.google.com/search?q=\(encodedQuery)")
        }
        return URL(string: "https://duckduckgo.com/?q=\(encodedQuery)")
    }

    static func parseDuckDuckGoHTML(_ html: String, maxResults: Int = 8) -> [WebSearchResult] {
        let pattern = #"<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        var results: [WebSearchResult] = []
        var seen = Set<String>()

        for (index, match) in matches.enumerated() {
            guard results.count < max(1, maxResults), match.numberOfRanges >= 3 else { continue }
            let rawHref = decodeHTMLEntities(ns.substring(with: match.range(at: 1)))
            let resolvedURL = unwrapDuckDuckGoRedirect(rawHref)
            guard !resolvedURL.isEmpty, seen.insert(resolvedURL).inserted else { continue }

            let title = cleanHTMLText(ns.substring(with: match.range(at: 2)))
            let nextStart = match.range.location + match.range.length
            let nextBoundary = index + 1 < matches.count ? matches[index + 1].range.location : min(ns.length, nextStart + 1_600)
            let chunkRange = NSRange(location: nextStart, length: max(0, min(1_600, nextBoundary - nextStart)))
            let snippet = extractSnippet(in: ns.substring(with: chunkRange))
            results.append(WebSearchResult(title: title.isEmpty ? resolvedURL : title, url: resolvedURL, snippet: snippet))
        }
        return results
    }

    static func extractReadablePage(html: String, baseURL: URL) -> WebPageSnapshot {
        let title = extractFirstMatch(pattern: #"<title[^>]*>(.*?)</title>"#, in: html)
            .map(cleanHTMLText) ?? baseURL.absoluteString

        var body = html
        for stripPattern in [
            #"<script\b[^>]*>.*?</script>"#,
            #"<style\b[^>]*>.*?</style>"#,
            #"<noscript\b[^>]*>.*?</noscript>"#,
            #"<!--.*?-->"#
        ] {
            if let regex = try? NSRegularExpression(pattern: stripPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                body = regex.stringByReplacingMatches(in: body, options: [], range: NSRange(location: 0, length: (body as NSString).length), withTemplate: " ")
            }
        }
        let readable = cleanHTMLText(body)
        let clippedText = String(readable.prefix(16_000))
        let links = extractLinks(from: html, baseURL: baseURL, maxLinks: 25)
        return WebPageSnapshot(url: baseURL.absoluteString, title: title, text: clippedText, links: links)
    }

    private static func unwrapDuckDuckGoRedirect(_ href: String) -> String {
        let fullHref = href.hasPrefix("//") ? "https:" + href : href
        if let components = URLComponents(string: fullHref),
           let target = components.queryItems?.first(where: { $0.name == "uddg" })?.value,
           !target.isEmpty {
            return target
        }
        return fullHref
    }

    private static func extractSnippet(in chunk: String) -> String {
        if let raw = extractFirstMatch(pattern: #"class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</(?:a|div|span)>"#, in: chunk) {
            return cleanHTMLText(raw)
        }
        return ""
    }

    private static func extractLinks(from html: String, baseURL: URL, maxLinks: Int) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: ##"<a[^>]*href="([^"#][^"]*)"[^>]*>"##, options: [.caseInsensitive]) else {
            return []
        }
        let ns = html as NSString
        var out: [String] = []
        var seen = Set<String>()
        for match in regex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard out.count < maxLinks, match.numberOfRanges >= 2 else { break }
            let raw = decodeHTMLEntities(ns.substring(with: match.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.lowercased().hasPrefix("javascript:"),
                  let resolved = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
                  let scheme = resolved.scheme?.lowercased(), ["http", "https"].contains(scheme) else { continue }
            let str = resolved.absoluteString
            if seen.insert(str).inserted {
                out.append(str)
            }
        }
        return out
    }

    private static func extractFirstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    static func cleanHTMLText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"<(?:br|p|div|li|h[1-6]|tr)\b[^>]*>"#, with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        text = decodeHTMLEntities(text)
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    static func decodeHTMLEntities(_ text: String) -> String {
        var out = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        if let regex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let ns = out as NSString
            let matches = regex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                if let code = Int(ns.substring(with: match.range(at: 1))), let scalar = UnicodeScalar(code) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return out
    }
}
