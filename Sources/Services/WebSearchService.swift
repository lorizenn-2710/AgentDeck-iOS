import Foundation

enum WebSearchService {
    static func search(query: String, maxResults: Int = 8) async throws -> [WebSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = BoundedHTTP.url("https://html.duckduckgo.com/html/?q=\(encoded)", schemes: ["https"]) else {
            throw BoundedHTTP.Failure.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, http) = try await BoundedHTTP.load(request, limit: 1_500_000, deadline: 25)
        guard (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw BoundedHTTP.Failure.invalidResponse
        }
        return WebSearchParser.parseDuckDuckGoHTML(html, maxResults: maxResults)
    }

    static func fetchPage(urlString: String) async throws -> WebPageSnapshot {
        guard let url = BoundedHTTP.url(urlString, schemes: ["http", "https"]) else {
            throw BoundedHTTP.Failure.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, http) = try await BoundedHTTP.load(request, limit: 2_000_000, deadline: 25)
        guard (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw BoundedHTTP.Failure.invalidResponse
        }
        let ctype = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ctype.contains("json") || ctype.contains("text/plain") {
            return WebPageSnapshot(url: url.absoluteString, title: url.host ?? url.absoluteString, text: String(text.prefix(16_000)), links: [])
        }
        return WebSearchParser.extractReadablePage(html: text, baseURL: url)
    }
}
