import Foundation
import Combine

struct BrowserBookmark: Codable, Identifiable, Equatable {
    var id: String { url }
    let title: String
    let url: String
}

enum BrowserNavigationAction: Equatable {
    case loadURL(URL)
    case goBack
    case goForward
    case reload
}

@MainActor
final class BrowserController: ObservableObject {
    @Published var omnibarText = "https://duckduckgo.com"
    @Published var currentURLString = "https://duckduckgo.com"
    @Published var pageTitle = "AgentDeck Browser"
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var pendingNavigation: BrowserNavigationAction?
    @Published var pendingNavigationNonce = 0
    @Published var pendingJSRequest: (id: UUID, script: String)?
    @Published var lastJSResult = ""
    @Published var consoleLogs: [WebConsoleEntry] = []
    @Published var bookmarks: [BrowserBookmark] = [
        BrowserBookmark(title: "DuckDuckGo Search", url: "https://duckduckgo.com"),
        BrowserBookmark(title: "Google AI Studio Keys", url: "https://aistudio.google.com/apikey"),
        BrowserBookmark(title: "OpenAI API Keys", url: "https://platform.openai.com/api-keys"),
        BrowserBookmark(title: "GitHub AgentDeck-iOS", url: "https://github.com/lorizenn-2710/AgentDeck-iOS"),
        BrowserBookmark(title: "PyPI Python Packages", url: "https://pypi.org")
    ]

    private var jsContinuations: [UUID: CheckedContinuation<String, Never>] = [:]
    var onConsoleError: ((String) -> Void)?

    func navigate(input: String, searchEngine: String = "duckduckgo") -> Bool {
        guard let url = WebSearchParser.normalizeInputToURL(input, searchEngine: searchEngine) else {
            return false
        }
        omnibarText = url.absoluteString
        currentURLString = url.absoluteString
        pendingNavigation = .loadURL(url)
        pendingNavigationNonce += 1
        return true
    }

    func goBack() {
        pendingNavigation = .goBack
        pendingNavigationNonce += 1
    }

    func goForward() {
        pendingNavigation = .goForward
        pendingNavigationNonce += 1
    }

    func reload() {
        pendingNavigation = .reload
        pendingNavigationNonce += 1
    }

    func appendConsole(_ entry: WebConsoleEntry) {
        consoleLogs.append(entry)
        if consoleLogs.count > 200 {
            consoleLogs.removeFirst(consoleLogs.count - 200)
        }
        if entry.level == "error" {
            onConsoleError?(entry.message)
        }
    }

    func clearConsole() {
        consoleLogs.removeAll()
    }

    func addBookmark(title: String, url: String) {
        guard !url.isEmpty, !bookmarks.contains(where: { $0.url == url }) else { return }
        bookmarks.insert(BrowserBookmark(title: title.isEmpty ? url : title, url: url), at: 0)
    }

    func evaluateJS(_ script: String) async -> String {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            jsContinuations[id] = continuation
            pendingJSRequest = (id: id, script: script)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(6))
                self?.completeJS(id: id, result: "Timed out or Browser tab is not mounted yet (switch to Workbench → Web Studio once to mount WebKit).")
            }
        }
    }

    func completeJS(id: UUID, result: String) {
        lastJSResult = result
        if let continuation = jsContinuations.removeValue(forKey: id) {
            continuation.resume(returning: result)
        }
    }
}
