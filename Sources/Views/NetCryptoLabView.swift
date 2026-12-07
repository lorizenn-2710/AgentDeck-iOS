import SwiftUI
import CryptoKit
import Network
import UIKit

@MainActor
final class LANServiceScanner: ObservableObject {
    @Published private(set) var discovered: [String] = []
    @Published private(set) var isScanning = false
    @Published private(set) var status = ""
    private var browsers: [NWBrowser] = []
    private var serviceResults: [String: [String]] = [:]
    private var deadline: Task<Void, Never>?
    private var generation = UUID()
    private let queue = DispatchQueue(label: "com.astrix.agentdeck.bonjour", qos: .utility)

    func startScan() {
        stopScan()
        let token = generation
        isScanning = true
        status = "Browsing local Bonjour services…"
        discovered = []
        serviceResults.removeAll()
        for type in ["_ssh._tcp", "_http._tcp", "_smb._tcp"] {
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let names = results.prefix(200).map { result in
                    if case .service(let name, let type, let domain, _) = result.endpoint {
                        return "\(name) [\(type) · \(domain)]"
                    }
                    return String(describing: result.endpoint)
                }
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.serviceResults[type] = names
                    self.discovered = Set(self.serviceResults.values.joined()).sorted()
                }
            }
            browser.stateUpdateHandler = { [weak self] state in
                let reason: String
                switch state {
                case .failed(let error): reason = error.localizedDescription
                case .waiting(let error): reason = error.localizedDescription
                default: return
                }
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.status = reason
                }
            }
            browsers.append(browser)
            browser.start(queue: queue)
        }
        deadline = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(20))
                guard let self, self.generation == token else { return }
                self.stopScan()
            } catch {}
        }
    }

    func stopScan() {
        generation = UUID()
        deadline?.cancel()
        deadline = nil
        for browser in browsers { browser.cancel() }
        browsers.removeAll()
        isScanning = false
        if status == "Browsing local Bonjour services…" { status = "" }
    }
}

@MainActor
private final class LabWebSocket: ObservableObject {
    @Published private(set) var log: [String] = []
    @Published private(set) var active = false
    private var session: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?

    func connect(_ input: String) {
        guard socket == nil, let url = BoundedHTTP.url(input, schemes: ["ws", "wss"]) else {
            append("Enter a ws:// or wss:// URL.")
            return
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 300
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: PrivateHTTPSessionDelegate(), delegateQueue: nil)
        let socket = session.webSocketTask(with: url)
        socket.maximumMessageSize = 65_536
        self.session = session
        self.socket = socket
        active = true
        append("Connecting to \(url.host ?? "endpoint")…")
        socket.resume()
        receiver = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard let self, self.socket === socket else { return }
                    switch message {
                    case .string(let text): self.append("<- \(text)")
                    case .data(let data): self.append("<- <binary \(data.count) B>")
                    @unknown default: break
                    }
                }
            } catch {
                guard let self, self.socket === socket else { return }
                self.append("Closed: \(error.localizedDescription)")
                self.close()
            }
        }
    }

    func close(logged: Bool = false) {
        let previous = socket
        socket = nil
        receiver?.cancel()
        receiver = nil
        previous?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        session = nil
        active = false
        if logged && previous != nil { append("Disconnected") }
    }

    func send(_ text: String) {
        guard let socket else { return }
        guard text.utf8.count <= 65_536 else { append("Message exceeds 64 KiB."); return }
        append("-> \(text)")
        socket.send(.string(text)) { [weak self, weak socket] error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor in
                guard let self, let socket, self.socket === socket else { return }
                self.append(message)
            }
        }
    }

    private func append(_ text: String) {
        log.append(AgentTurnPolicy.clip(text, bytes: 2_048))
        if log.count > 100 { log.removeFirst() }
    }
}

struct NetCryptoLabView: View {
    @State private var mode = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    private var appearance = DeckAppearance()

    // REST Client
    @State private var httpMethod = "GET"
    @State private var urlInput = "https://httpbin.org/get"
    @State private var headerKey = ""
    @State private var headerVal = ""
    @State private var requestBody = ""
    @State private var responseStatus = ""
    @State private var responseLatencyMs = 0
    @State private var responseText = ""
    @State private var requestTask: Task<Void, Never>?

    // WebSocket
    @State private var wsURL = "wss://echo.websocket.events"
    @State private var wsMessage = "Hello from AgentDeck iOS"
    @StateObject private var webSocket = LabWebSocket()

    // LAN Bonjour
    @StateObject private var lanScanner = LANServiceScanner()

    // CyberChef / Crypto / Regex
    @State private var chefInput = ""
    @State private var chefOutput = ""
    @State private var regexTask: Task<Void, Never>?
    @State private var regexPattern = #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#

    var body: some View {
        VStack(spacing: 0) {
            Picker("Lab", selection: $mode) {
                Text("REST API").tag(0)
                Text("WebSocket").tag(1)
                Text("LAN Scan").tag(2)
                Text("CyberChef").tag(3)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)

            switch mode {
            case 0: restClientView
            case 1: webSocketView
            case 2: lanScanView
            default: cyberChefView
            }
        }
        .background(appearance.background)
        .navigationTitle("Net & Crypto Lab")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            stopNetworkTasks()
            regexTask?.cancel()
            regexTask = nil
        }
        .onChange(of: mode) { _, _ in stopNetworkTasks() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stopNetworkTasks() }
        }
    }

    // MARK: - REST API Client

    private var restClientView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Picker("Method", selection: $httpMethod) {
                        ForEach(["GET", "POST", "PUT", "PATCH", "DELETE"], id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))

                    TextField("https://api.example.com/...", text: $urlInput)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(10)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                }

                HStack(spacing: 8) {
                    TextField("Header Key (optional)", text: $headerKey)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 8))
                    TextField("Header Value", text: $headerVal)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 8))
                }

                if httpMethod != "GET" {
                    TextEditor(text: $requestBody)
                        .font(.caption.monospaced())
                        .scrollContentBackground(.hidden)
                        .frame(height: 84)
                        .padding(8)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                }

                HStack(spacing: 10) {
                    Button {
                        requestTask = Task {
                            await sendHTTP()
                            if !Task.isCancelled { requestTask = nil }
                        }
                    } label: {
                        Label(requestTask != nil ? "Sending..." : "Send Request", systemImage: "paperplane.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(appearance.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(requestTask != nil)

                    Button("Copy cURL") {
                        var cmd = "curl -X \(httpMethod) \(ShellSyntax.quote(urlInput))"
                        if !headerKey.isEmpty { cmd += " -H \(ShellSyntax.quote(headerKey + ": " + headerVal))" }
                        if !requestBody.isEmpty && httpMethod != "GET" { cmd += " -d \(ShellSyntax.quote(requestBody))" }
                        UIPasteboard.general.string = cmd
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }

                if !responseStatus.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(responseStatus)
                                .font(.caption.monospaced().weight(.bold))
                                .foregroundStyle(responseStatus.contains("20") ? appearance.accent : appearance.warning)
                            Spacer()
                            Text("\(responseLatencyMs) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Button("Copy") { UIPasteboard.general.string = responseText }
                                .font(.caption2.weight(.semibold))
                        }
                        Text(verbatim: responseText)
                            .font(appearance.mono)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - WebSocket Tester

    private var webSocketView: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("wss://...", text: $wsURL)
                    .font(.caption.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(10)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                Button(webSocket.active ? "Close" : "Connect") {
                    if webSocket.active { webSocket.close(logged: true) }
                    else { webSocket.connect(wsURL) }
                }
                .buttonStyle(.borderedProminent)
                .tint(webSocket.active ? appearance.danger : appearance.accent)
            }
            .padding(.horizontal, 14)

            HStack(spacing: 8) {
                TextField("Payload message...", text: $wsMessage)
                    .font(.caption.monospaced())
                    .padding(10)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                Button("Send") { webSocket.send(wsMessage) }
                    .buttonStyle(.bordered)
                    .disabled(!webSocket.active)
            }
            .padding(.horizontal, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(webSocket.log.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(line.hasPrefix("->") ? appearance.accent : appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - LAN Bonjour Scanner

    private var lanScanView: some View {
        VStack(spacing: 10) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                Text("Wi-Fi IP: \(WebDevServerService.wifiIPAddress() ?? "Unavailable")")
                    .font(.caption.monospaced())
                    .foregroundStyle(appearance.info)
                Button(lanScanner.isScanning ? "Stop Scan" : "Scan LAN") {
                    if lanScanner.isScanning { lanScanner.stopScan() }
                    else { lanScanner.startScan() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(lanScanner.isScanning ? appearance.danger : appearance.accent)
            }
            .padding(.horizontal, 14)

            List {
                if lanScanner.discovered.isEmpty {
                    Text(lanScanner.status.isEmpty ? "Scan for local SSH, HTTP and SMB services." : lanScanner.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .listRowBackground(appearance.panel)
                } else {
                    ForEach(lanScanner.discovered, id: \.self) { service in
                        HStack {
                            Image(systemName: "network").foregroundStyle(appearance.accent)
                            Text(service)
                                .font(.caption.monospaced())
                                .foregroundStyle(appearance.text)
                        }
                        .listRowBackground(appearance.panel)
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - CyberChef Offline Bench

    private var cyberChefView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("INPUT TEXT / JWT / HEX / BASE64")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $chefInput)
                    .font(.caption.monospaced())
                    .scrollContentBackground(.hidden)
                    .frame(height: 100)
                    .padding(8)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chefButton("B64 Enc") { chefOutput = Data(chefInput.utf8).base64EncodedString() }
                        chefButton("B64 Dec") {
                            if let d = Data(base64Encoded: chefInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                               let s = String(data: d, encoding: .utf8) { chefOutput = s }
                            else { chefOutput = "Invalid Base64" }
                        }
                        chefButton("JWT Decode") { chefOutput = decodeJWT(chefInput) }
                        chefButton("SHA-256") {
                            chefOutput = SHA256.hash(data: Data(chefInput.utf8)).map { String(format: "%02x", $0) }.joined()
                        }
                        chefButton("Hex Enc") {
                            chefOutput = Data(chefInput.utf8).map { String(format: "%02x", $0) }.joined(separator: " ")
                        }
                        chefButton("URL Enc") {
                            chefOutput = chefInput.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? chefInput
                        }
                        chefButton("JSON Pretty") {
                            if let obj = try? JSONSerialization.jsonObject(with: Data(chefInput.utf8)),
                               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                               let s = String(data: pretty, encoding: .utf8) { chefOutput = s }
                            else { chefOutput = "Invalid JSON" }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Regex pattern", text: $regexPattern)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(8)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 8))
                    Button("Match Regex") {
                        let pattern = regexPattern
                        let input = chefInput
                        regexTask = Task {
                            let work = Task.detached(priority: .utility) { Self.testRegex(pattern: pattern, in: input) }
                            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                            guard !Task.isCancelled else { return }
                            chefOutput = result
                            regexTask = nil
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .disabled(regexTask != nil)
                }

                if !chefOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("OUTPUT")
                                .font(.caption2.monospaced().weight(.bold))
                                .foregroundStyle(appearance.accent)
                            Spacer()
                            Button("Copy") { UIPasteboard.general.string = chefOutput }
                                .font(.caption2.weight(.semibold))
                        }
                        Text(chefOutput)
                            .font(.caption.monospaced())
                            .foregroundStyle(appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func chefButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.monospaced().weight(.semibold))
            .foregroundStyle(appearance.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(appearance.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(appearance.accent.opacity(0.3), lineWidth: 0.75))
    }

    // MARK: - Helpers

    private func sendHTTP() async {
        guard let url = BoundedHTTP.url(urlInput, schemes: ["http", "https"]) else {
            responseStatus = "Invalid URL"
            return
        }
        let key = headerKey.trimmingCharacters(in: .whitespaces)
        let validHeader = key.isEmpty || key.range(of: "^[A-Za-z0-9!#$%&'*+.^_|~-]+$", options: .regularExpression) != nil
        guard validHeader, !headerVal.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              requestBody.utf8.count <= 262_144 else {
            responseStatus = "Invalid header or request body exceeds 256 KiB"
            responseText = ""
            return
        }
        responseText = ""
        responseStatus = ""
        let start = Date()
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = httpMethod
        if !key.isEmpty { req.setValue(headerVal, forHTTPHeaderField: key) }
        if httpMethod != "GET" && !requestBody.isEmpty {
            req.httpBody = Data(requestBody.utf8)
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        do {
            let (data, resp) = try await BoundedHTTP.load(req, limit: 262_144)
            try Task.checkCancellation()
            responseLatencyMs = Int(Date().timeIntervalSince(start) * 1000)
            let code = resp.statusCode
            responseStatus = "HTTP \(code) · \(data.count) bytes"
            if let obj = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                responseText = AgentTurnPolicy.clip(text, bytes: 32_768)
            } else {
                responseText = AgentTurnPolicy.clip(String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>", bytes: 32_768)
            }
        } catch {
            guard !Task.isCancelled else { return }
            responseStatus = "Error"
            responseText = error.localizedDescription
        }
    }

    private func stopNetworkTasks() {
        requestTask?.cancel()
        requestTask = nil
        webSocket.close()
        lanScanner.stopScan()
    }

    private func decodeJWT(_ raw: String) -> String {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count >= 2 else { return "Invalid JWT (expected header.payload.signature)" }
        func decodePart(_ s: Substring) -> String {
            var b64 = String(s).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while b64.count % 4 != 0 { b64 += "=" }
            guard let data = Data(base64Encoded: b64) else { return "<invalid base64>" }
            if let obj = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                return text
            }
            return String(data: data, encoding: .utf8) ?? "<binary>"
        }
        return "HEADER:\n\(decodePart(parts[0]))\n\nPAYLOAD:\n\(decodePart(parts[1]))"
    }

    private nonisolated static func testRegex(pattern: String, in text: String) -> String {
        guard pattern.utf8.count <= 1_024, text.utf8.count <= 32_768 else {
            return "Regex limit: 1 KiB pattern and 32 KiB input."
        }
        do {
            let regex = try NSRegularExpression(pattern: pattern)
            let limit = ProcessInfo.processInfo.systemUptime + 0.5
            var matches: [String] = []
            var timedOut = false
            regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { result, _, stop in
                if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= limit {
                    timedOut = true
                    stop.pointee = true
                    return
                }
                guard let result, let range = Range(result.range, in: text) else { return }
                matches.append("#\(matches.count + 1): \(text[range])")
                if matches.count >= 100 { stop.pointee = true }
            }
            if timedOut { matches.append("Regex exceeded the time limit.") }
            return matches.isEmpty ? "(0 matches)" : matches.joined(separator: "\n")
        } catch {
            return "Regex error: \(error.localizedDescription)"
        }
    }
}
