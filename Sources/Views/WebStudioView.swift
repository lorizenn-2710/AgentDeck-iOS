import SwiftUI
import WebKit
import UIKit

struct WebConsoleEntry: Identifiable, Equatable {
    let id = UUID()
    let level: String
    let message: String
    let timestamp = Date()
}

private enum ConsoleInjection {
    static let script = """
    (function() {
      if (window.__agentDeckHooked) return;
      window.__agentDeckHooked = true;
      function send(level, args) {
        try {
          var msg = Array.prototype.slice.call(args).map(function(a) {
            return typeof a === 'object' ? JSON.stringify(a) : String(a);
          }).join(' ');
          window.webkit.messageHandlers.agentDeckConsole.postMessage({ level: level, message: msg });
        } catch (e) {}
      }
      ['log', 'warn', 'error'].forEach(function(lvl) {
        var orig = console[lvl];
        console[lvl] = function() { send(lvl, arguments); if (orig) orig.apply(console, arguments); };
      });
      window.addEventListener('error', function(ev) {
        send('error', [ev.message + ' (' + (ev.filename || '') + ':' + (ev.lineno || 0) + ')']);
      });
    })();
    """
}

struct LiveWebViewRepresentable: UIViewRepresentable {
    let fileURL: URL?
    let serverURL: URL?
    let reloadToken: Int
    let onConsole: (WebConsoleEntry) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onConsole: onConsole) }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: ConsoleInjection.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.add(context.coordinator, name: "agentDeckConsole")

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onConsole = onConsole
        guard context.coordinator.lastReload != reloadToken
            || context.coordinator.lastURL != (serverURL ?? fileURL) else { return }
        context.coordinator.lastReload = reloadToken
        context.coordinator.lastURL = serverURL ?? fileURL

        if let serverURL {
            webView.load(URLRequest(url: serverURL, cachePolicy: .reloadIgnoringLocalCacheData))
        } else if let fileURL {
            webView.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent())
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "agentDeckConsole")
        coordinator.onConsole = { _ in }
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onConsole: (WebConsoleEntry) -> Void
        var lastReload = -1
        var lastURL: URL?

        init(onConsole: @escaping (WebConsoleEntry) -> Void) {
            self.onConsole = onConsole
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let level = body["level"] as? String,
                  let text = body["message"] as? String else { return }
            onConsole(WebConsoleEntry(level: level, message: AgentTurnPolicy.clip(text, bytes: 2_000)))
        }
    }
}

struct InteractiveBrowserWebView: UIViewRepresentable {
    @ObservedObject var controller: BrowserController

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeUIView(context: Context) -> WKWebView {
        let userContent = WKUserContentController()
        userContent.addUserScript(WKUserScript(source: ConsoleInjection.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        userContent.add(context.coordinator, name: "agentDeckConsole")

        let config = WKWebViewConfiguration()
        config.userContentController = userContent
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black

        if let initial = URL(string: controller.currentURLString) {
            webView.load(URLRequest(url: initial))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastNavNonce != controller.pendingNavigationNonce,
           let action = controller.pendingNavigation {
            context.coordinator.lastNavNonce = controller.pendingNavigationNonce
            switch action {
            case .loadURL(let url): webView.load(URLRequest(url: url))
            case .goBack: if webView.canGoBack { webView.goBack() }
            case .goForward: if webView.canGoForward { webView.goForward() }
            case .reload: webView.reload()
            }
        }
        if let pendingJS = controller.pendingJSRequest,
           context.coordinator.lastJSID != pendingJS.id {
            context.coordinator.lastJSID = pendingJS.id
            webView.evaluateJavaScript(pendingJS.script) { value, error in
                let output: String
                if let error {
                    output = "JS Error: \(error.localizedDescription)"
                } else if let value {
                    output = String(describing: value)
                } else {
                    output = "undefined"
                }
                Task { @MainActor in
                    self.controller.completeJS(id: pendingJS.id, result: String(output.prefix(8_000)))
                }
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "agentDeckConsole")
        webView.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let controller: BrowserController
        var lastNavNonce = -1
        var lastJSID: UUID?

        init(controller: BrowserController) {
            self.controller = controller
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let level = body["level"] as? String,
                  let text = body["message"] as? String else { return }
            controller.appendConsole(WebConsoleEntry(level: level, message: AgentTurnPolicy.clip(text, bytes: 2_000)))
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            controller.isLoading = true
            syncState(webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            controller.isLoading = false
            syncState(webView)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            controller.isLoading = false
            syncState(webView)
            controller.appendConsole(WebConsoleEntry(level: "error", message: error.localizedDescription))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            controller.isLoading = false
            syncState(webView)
            controller.appendConsole(WebConsoleEntry(level: "error", message: error.localizedDescription))
        }

        private func syncState(_ webView: WKWebView) {
            if let urlStr = webView.url?.absoluteString {
                controller.currentURLString = urlStr
                controller.omnibarText = urlStr
            }
            if let title = webView.title, !title.isEmpty {
                controller.pageTitle = title
            }
            controller.canGoBack = webView.canGoBack
            controller.canGoForward = webView.canGoForward
        }
    }
}

struct WebStudioView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var webServer: WebDevServerService
    @EnvironmentObject private var browser: BrowserController
    @Environment(\.openURL) private var openURL

    @State private var studioMode = 0 // 0 = Web Browser, 1 = Local Studio
    @State private var htmlFiles: [String] = []
    @State private var selectedHTML = ""
    @State private var reloadToken = 0
    @State private var consoleLogs: [WebConsoleEntry] = []
    @State private var showConsole = false
    @State private var jsCommandInput = ""
    @State private var portInput = "8080"
    @State private var exposeOnLAN = false
    @State private var statusAlert: String?
    private let appearance = DeckAppearance()

    private var selectedFileURL: URL? {
        guard !selectedHTML.isEmpty else { return nil }
        return try? container.workspace.resolveWorkspacePath(selectedHTML)
    }

    private var selectedFolderRel: String {
        guard !selectedHTML.isEmpty else { return "" }
        let comps = selectedHTML.split(separator: "/")
        return comps.count > 1 ? comps.dropLast().joined(separator: "/") : ""
    }

    var body: some View {
        VStack(spacing: 0) {
            modeHeaderBar
            if studioMode == 0 {
                browserModeContent
            } else {
                localStudioContent
            }
            if showConsole {
                devToolsDrawer
            }
        }
        .navigationTitle(studioMode == 0 ? "Trình duyệt Web" : "Studio Web")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshHTMLFiles() }
        .alert("Studio Web", isPresented: Binding(get: { statusAlert != nil }, set: { if !$0 { statusAlert = nil } })) {
            Button("Đóng") { statusAlert = nil }
        } message: { Text(statusAlert ?? "") }
    }

    private var modeHeaderBar: some View {
        HStack(spacing: 8) {
            Picker("Chế độ", selection: $studioMode) {
                Text("Trình duyệt").tag(0)
                Text("Studio Web").tag(1)
            }
            .pickerStyle(.segmented)

            Button {
                showConsole.toggle()
            } label: {
                Image(systemName: "terminal")
                    .foregroundStyle(showConsole ? appearance.accent : .secondary)
                    .frame(width: 32, height: 32)
                    .background(appearance.panel, in: Circle())
            }
            .accessibilityLabel("Bật/tắt bảng điều khiển DevTools")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.background)
        .overlay(alignment: .bottom) { Divider().overlay(appearance.border) }
    }

    private var browserModeContent: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button { browser.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!browser.canGoBack)
                        .accessibilityLabel("Quay lại trang trước")
                    Button { browser.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!browser.canGoForward)
                        .accessibilityLabel("Tiến tới trang sau")

                    TextField("Tìm kiếm hoặc nhập URL...", text: $browser.omnibarText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit {
                            if !browser.navigate(input: browser.omnibarText) {
                                statusAlert = "Hãy nhập từ khóa tìm kiếm hoặc URL."
                            }
                        }

                    Button { browser.reload() } label: {
                        Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
                    }
                    .accessibilityLabel(browser.isLoading ? "Dừng tải trang" : "Tải lại trang")

                    Menu {
                        Button("Đánh dấu trang", systemImage: "bookmark") {
                            browser.addBookmark(title: browser.pageTitle, url: browser.currentURLString)
                        }
                        Button("Gửi trang & lỗi JS cho AI", systemImage: "sparkles") {
                            sendBrowserContextToAgent()
                        }
                        Button("Lưu nội dung trang vào Workspace", systemImage: "square.and.arrow.down") {
                            Task { await savePageSnapshot() }
                        }
                        if let u = URL(string: browser.currentURLString) {
                            Button("Mở bằng Safari", systemImage: "safari") { openURL(u) }
                        }
                        Divider()
                        ForEach(browser.bookmarks) { mark in
                            Button(mark.title) { _ = browser.navigate(input: mark.url) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Tùy chọn trình duyệt")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .background(appearance.panel)

            InteractiveBrowserWebView(controller: browser)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var localStudioContent: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(htmlFiles, id: \.self) { path in
                            Button(path) {
                                selectedHTML = path
                                consoleLogs.removeAll()
                                reloadToken += 1
                            }
                        }
                        Divider()
                        Button("Tạo dự án web mẫu (web-demo)", systemImage: "plus.rectangle.on.folder") {
                            createStarter()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe").foregroundStyle(appearance.info)
                            Text(selectedHTML.isEmpty ? "Chọn tệp HTML" : selectedHTML)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(appearance.text)
                                .lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(appearance.panel, in: Capsule())
                        .overlay(Capsule().strokeBorder(appearance.border, lineWidth: 0.75))
                    }

                    Spacer()

                    Button {
                        consoleLogs.removeAll()
                        reloadToken += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .frame(width: 32, height: 32)
                            .background(appearance.panel, in: Circle())
                    }
                    .accessibilityLabel("Tải lại bản xem trước")
                }

                if !webServer.isRunning && !webServer.isStarting {
                    Toggle("Chia sẻ trong mạng LAN", isOn: $exposeOnLAN)
                        .font(.subheadline)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { serverStatus; Spacer(minLength: 4); serverControls }
                    VStack(alignment: .leading, spacing: 4) { serverStatus; serverControls }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(appearance.background)
            .overlay(alignment: .bottom) { Divider().overlay(appearance.border) }

            if selectedFileURL != nil || webServer.isRunning {
                LiveWebViewRepresentable(
                    fileURL: selectedFileURL,
                    serverURL: previewServerURL,
                    reloadToken: reloadToken,
                    onConsole: { entry in
                        consoleLogs.append(entry)
                        if consoleLogs.count > 120 { consoleLogs.removeFirst() }
                        if entry.level == "error" {
                            container.diagnostics.record(.error, .web, "Lỗi JS Studio Web cục bộ", detail: entry.message)
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                localEmptyPlaceholder
            }
        }
    }

    private var localEmptyPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "safari")
                .font(.system(size: 42))
                .foregroundStyle(appearance.info)
            Text("Studio HTML / CSS / JS trực tiếp")
                .font(.headline)
                .foregroundStyle(appearance.text)
            Text("Xem trước dự án web cục bộ hoặc chạy máy chủ HTTP trong mạng LAN ngay trên iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Tạo dự án web mẫu") { createStarter() }
                .buttonStyle(.borderedProminent)
                .tint(appearance.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.background)
    }

    private var devToolsDrawer: some View {
        let activeLogs = studioMode == 0 ? browser.consoleLogs : consoleLogs
        return VStack(spacing: 0) {
            Divider().overlay(appearance.border)
            HStack {
                Text("BẢNG ĐIỀU KHIỂN DEVTOOLS (\(activeLogs.count))")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Xóa") {
                    if studioMode == 0 { browser.clearConsole() }
                    else { consoleLogs.removeAll() }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(appearance.panel)

            if studioMode == 0 {
                HStack(spacing: 6) {
                    TextField("Chạy JS (ví dụ: document.title)", text: $jsCommandInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("Chạy") {
                        let code = jsCommandInput
                        jsCommandInput = ""
                        Task {
                            let res = await browser.evaluateJS(code)
                            browser.appendConsole(WebConsoleEntry(level: "log", message: "=> \(res)"))
                        }
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(appearance.background)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if activeLogs.isEmpty {
                        Text("Kết quả console.log / warn / error hiện ở đây.")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(activeLogs) { log in
                            Text("[\(log.level.uppercased())] \(log.message)")
                                .font(.caption.monospaced())
                                .foregroundStyle(log.level == "error" ? appearance.danger : log.level == "warn" ? appearance.warning : appearance.accent)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(10)
            }
            .frame(height: 120)
            .background(appearance.background)
        }
    }

    private var previewServerURL: URL? {
        guard webServer.isRunning, webServer.servedRelativeDir == selectedFolderRel,
              let root = URL(string: webServer.localURLString) else { return nil }
        guard let file = selectedFileURL else { return root }
        return root.appendingPathComponent(file.lastPathComponent)
    }

    private var serverStatus: some View {
        Text(webServer.statusMessage)
            .font(.caption.monospaced())
            .foregroundStyle(webServer.isRunning ? appearance.accent : .secondary)
            .textSelection(.enabled)
    }

    @ViewBuilder
    private var serverControls: some View {
        if webServer.isRunning || webServer.isStarting {
            Menu("Máy chủ") {
                Button("Mở trong Safari", systemImage: "safari") {
                    if let url = previewServerURL ?? URL(string: webServer.localURLString) { openURL(url) }
                }
                .disabled(!webServer.isRunning)
                Button("Sao chép URL", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = webServer.lanURLString ?? webServer.localURLString
                }
                .disabled(!webServer.isRunning)
                Button("Dừng", systemImage: "stop", role: .destructive) { webServer.stop() }
            }
            .buttonStyle(.bordered)
        } else {
            HStack {
                TextField("Port", text: $portInput)
                    .keyboardType(.numberPad)
                    .font(.caption.monospaced())
                    .frame(minWidth: 48, idealWidth: 58, maxWidth: 90)
                    .textFieldStyle(.roundedBorder)
                Button("Serve") {
                    guard let port = UInt16(portInput), port > 0 else {
                        statusAlert = "Enter a port between 1 and 65535."
                        return
                    }
                    if !webServer.start(relativeDir: selectedFolderRel, port: port, exposeOnLAN: exposeOnLAN) {
                        statusAlert = webServer.statusMessage
                    }
                    exposeOnLAN = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func sendBrowserContextToAgent() {
        let errs = browser.consoleLogs.filter { $0.level == "error" }.suffix(10).map(\.message).joined(separator: "\n")
        container.addToAgentDraft("""
        Inspect the current Web Browser page (\(browser.currentURLString) — \(browser.pageTitle)) via `web_fetch` or `browser_control`.
        Console errors:
        \(errs.isEmpty ? "None" : errs)
        """)
    }

    private func savePageSnapshot() async {
        do {
            let page = try await WebSearchService.fetchPage(urlString: browser.currentURLString)
            let name = "web-captures/\(Date().timeIntervalSince1970.rounded()).md"
            try container.workspace.writeFile(name, content: "# \(page.title)\nSource: \(page.url)\n\n\(page.text)\n")
            statusAlert = "Saved readable page to \(name)"
        } catch {
            statusAlert = error.localizedDescription
        }
    }

    private func refreshHTMLFiles() {
        let all = container.workspace.listAllFilesRecursive()
        htmlFiles = all
            .filter { !$0.isDirectory && ["html", "htm"].contains(URL(fileURLWithPath: $0.relativePath).pathExtension.lowercased()) }
            .map(\.relativePath)
        if !htmlFiles.contains(selectedHTML) { selectedHTML = htmlFiles.first ?? "" }
    }

    private func createStarter() {
        do {
            let entry = try webServer.scaffoldStarterWebProject(in: "web-demo")
            refreshHTMLFiles()
            selectedHTML = entry
            consoleLogs.removeAll()
            reloadToken += 1
        } catch {
            statusAlert = error.localizedDescription
        }
    }
}
