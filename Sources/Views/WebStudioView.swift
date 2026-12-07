import SwiftUI
import WebKit
import UIKit

struct WebConsoleEntry: Identifiable, Equatable {
    let id = UUID()
    let level: String
    let message: String
    let timestamp = Date()
}

struct LiveWebViewRepresentable: UIViewRepresentable {
    let fileURL: URL?
    let serverURL: URL?
    let reloadToken: Int
    let onConsole: (WebConsoleEntry) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onConsole: onConsole) }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let bridgeJS = """
        (function() {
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
        controller.addUserScript(WKUserScript(source: bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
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

struct WebStudioView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var webServer: WebDevServerService
    @Environment(\.openURL) private var openURL

    @State private var htmlFiles: [String] = []
    @State private var selectedHTML: String = ""
    @State private var reloadToken = 0
    @State private var consoleLogs: [WebConsoleEntry] = []
    @State private var showConsole = true
    @State private var portInput = "8080"
    @State private var exposeOnLAN = false
    @State private var statusAlert: String?
    private var appearance = DeckAppearance()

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
            // Top Studio Bar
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
                        Button("Create Starter Web App (web-demo)", systemImage: "plus.rectangle.on.folder") {
                            createStarter()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe").foregroundStyle(appearance.info)
                            Text(selectedHTML.isEmpty ? "Select HTML file" : selectedHTML)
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
                    .accessibilityLabel("Reload preview")

                    Button {
                        showConsole.toggle()
                    } label: {
                        Image(systemName: "terminal")
                            .foregroundStyle(showConsole ? appearance.accent : .secondary)
                            .frame(width: 32, height: 32)
                            .background(appearance.panel, in: Circle())
                    }
                    .accessibilityLabel("Toggle DevTools console")
                }

                if !webServer.isRunning && !webServer.isStarting {
                    Toggle("Expose on LAN", isOn: $exposeOnLAN)
                        .font(.subheadline)
                        .accessibilityHint("Shares the selected project without authentication on the current Wi-Fi network")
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

            // Live WebView Preview
            if selectedFileURL != nil || webServer.isRunning {
                LiveWebViewRepresentable(
                    fileURL: selectedFileURL,
                    serverURL: previewServerURL,
                    reloadToken: reloadToken,
                    onConsole: { entry in
                        consoleLogs.append(entry)
                        if consoleLogs.count > 120 { consoleLogs.removeFirst() }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "safari")
                        .font(.system(size: 42))
                        .foregroundStyle(appearance.info)
                    Text("HTML / CSS / JS Live Studio")
                        .font(.headline)
                        .foregroundStyle(appearance.text)
                    Text("Preview web projects live with a built-in JS console or start a local HTTP server to test directly in Safari.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("Create Starter Web Project") {
                        createStarter()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(appearance.background)
            }

            // Collapsible DevTools Console
            if showConsole {
                Divider().overlay(appearance.border)
                VStack(spacing: 0) {
                    HStack {
                        Text("DEVTOOLS CONSOLE (\(consoleLogs.count))")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { consoleLogs.removeAll() }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(appearance.panel)

                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            if consoleLogs.isEmpty {
                                Text("console.log / warn / error output appears here.")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(consoleLogs) { log in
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
        }
        .navigationTitle("Web Studio")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshHTMLFiles() }
        .alert("Web Studio", isPresented: Binding(get: { statusAlert != nil }, set: { if !$0 { statusAlert = nil } })) {
            Button("OK") { statusAlert = nil }
        } message: { Text(statusAlert ?? "") }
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
            Menu("Server") {
                Button("Open in Safari", systemImage: "safari") {
                    if let url = previewServerURL ?? URL(string: webServer.localURLString) { openURL(url) }
                }
                .disabled(!webServer.isRunning)
                Button("Copy URL", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = webServer.lanURLString ?? webServer.localURLString
                }
                .disabled(!webServer.isRunning)
                Button("Stop", systemImage: "stop", role: .destructive) { webServer.stop() }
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
