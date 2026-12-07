import SwiftUI
import CryptoKit
import Network
import UIKit

@MainActor
final class LANServiceScanner: ObservableObject {
    @Published var discovered: [String] = []
    @Published var isScanning = false
    private var browsers: [NWBrowser] = []

    func startScan() {
        stopScan()
        isScanning = true
        discovered = []
        let types = ["_ssh._tcp", "_http._tcp", "_smb._tcp"]
        for serviceType in types {
            let descriptor = NWBrowser.Descriptor.bonjour(type: serviceType, domain: "local.")
            let browser = NWBrowser(for: descriptor, using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                let names = results.map { res -> String in
                    switch res.endpoint {
                    case .service(let name, let type, let domain, _):
                        return "\(name) [\(type) · \(domain)]"
                    default:
                        return String(describing: res.endpoint)
                    }
                }
                Task { @MainActor in
                    guard let self else { return }
                    let merged = Set(self.discovered + names)
                    self.discovered = merged.sorted()
                }
            }
            browser.start(queue: DispatchQueue.global(qos: .utility))
            browsers.append(browser)
        }
    }

    func stopScan() {
        for b in browsers { b.cancel() }
        browsers.removeAll()
        isScanning = false
    }
}

struct NetCryptoLabView: View {
    @State private var mode = 0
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
    @State private var isSendingHTTP = false

    // WebSocket
    @State private var wsURL = "wss://echo.websocket.events"
    @State private var wsMessage = "Hello from AgentDeck iOS"
    @State private var wsLog: [String] = []
    @State private var wsTask: URLSessionWebSocketTask?

    // LAN Bonjour
    @StateObject private var lanScanner = LANServiceScanner()

    // CyberChef / Crypto / Regex
    @State private var chefInput = ""
    @State private var chefOutput = ""
    @State private var regexPattern = #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Z|a-z]{2,}\b"#

    var body: some View {
        VStack(spacing: 0) {
            Picker("Lab", selection: $mode) {
                Text("REST API").tag(0)
                Text("WebSocket").tag(1)
                Text("LAN Scan").tag(2)
                Text("CyberChef").tag(3)
            }
            .pickerStyle(.segmented)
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
            wsTask?.cancel(with: .goingAway, reason: nil)
            lanScanner.stopScan()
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
                        Task { await sendHTTP() }
                    } label: {
                        Label(isSendingHTTP ? "Sending..." : "Send Request", systemImage: "paperplane.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(appearance.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isSendingHTTP)

                    Button("Copy cURL") {
                        var cmd = "curl -X \(httpMethod) '\(urlInput)'"
                        if !headerKey.isEmpty { cmd += " -H '\(headerKey): \(headerVal)'" }
                        if !requestBody.isEmpty && httpMethod != "GET" { cmd += " -d '\(requestBody)'" }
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
                        Text(CodePresentation.syntax(responseText, language: "json", base: appearance.text))
                            .font(.system(size: 11, design: .monospaced))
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
                Button(wsTask == nil ? "Connect" : "Close") {
                    if wsTask == nil { connectWS() }
                    else { disconnectWS() }
                }
                .buttonStyle(.borderedProminent)
                .tint(wsTask == nil ? appearance.accent : appearance.danger)
            }
            .padding(.horizontal, 14)

            HStack(spacing: 8) {
                TextField("Payload message...", text: $wsMessage)
                    .font(.caption.monospaced())
                    .padding(10)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                Button("Send") { sendWS() }
                    .buttonStyle(.bordered)
                    .disabled(wsTask == nil)
            }
            .padding(.horizontal, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(wsLog.enumerated()), id: \.offset) { _, line in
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
            HStack {
                Text("Wi-Fi IP: \(WebDevServerService.wifiIPAddress() ?? "Unavailable")")
                    .font(.caption.monospaced())
                    .foregroundStyle(appearance.info)
                Spacer()
                Button(lanScanner.isScanning ? "Stop Scan" : "Scan LAN (_ssh / _http / _smb)") {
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
                    Text(lanScanner.isScanning ? "Browsing local Bonjour services..." : "Tap Scan LAN to discover local SSH, HTTP, and SMB servers on your Wi-Fi network.")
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
                        chefOutput = testRegex(pattern: regexPattern, in: chefInput)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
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
        guard let url = URL(string: urlInput.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            responseStatus = "Invalid URL"
            return
        }
        isSendingHTTP = true
        defer { isSendingHTTP = false }
        let start = Date()
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = httpMethod
        if !headerKey.isEmpty { req.setValue(headerVal, forHTTPHeaderField: headerKey) }
        if httpMethod != "GET" && !requestBody.isEmpty {
            req.httpBody = Data(requestBody.utf8)
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            responseLatencyMs = Int(Date().timeIntervalSince(start) * 1000)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            responseStatus = "HTTP \(code) · \(data.count) bytes"
            if let obj = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                responseText = text
            } else {
                responseText = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
            }
        } catch {
            responseStatus = "Error"
            responseText = error.localizedDescription
        }
    }

    private func connectWS() {
        guard let url = URL(string: wsURL.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        let task = URLSession.shared.webSocketTask(with: url)
        wsTask = task
        task.resume()
        wsLog.append("== Connected \(wsURL)")
        receiveWSLoop(task)
    }

    private func disconnectWS() {
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        wsLog.append("== Disconnected")
    }

    private func sendWS() {
        guard let task = wsTask else { return }
        let msg = wsMessage
        wsLog.append("-> \(msg)")
        task.send(.string(msg)) { err in
            if let err {
                DispatchQueue.main.async { wsLog.append("!! \(err.localizedDescription)") }
            }
        }
    }

    private func receiveWSLoop(_ task: URLSessionWebSocketTask) {
        task.receive { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let s): wsLog.append("<- \(s)")
                    case .data(let d): wsLog.append("<- <binary \(d.count) B>")
                    @unknown default: break
                    }
                    if wsTask === task { receiveWSLoop(task) }
                case .failure(let err):
                    wsLog.append("!! \(err.localizedDescription)")
                    if wsTask === task { wsTask = nil }
                }
            }
        }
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

    private func testRegex(pattern: String, in text: String) -> String {
        do {
            let rx = try NSRegularExpression(pattern: pattern)
            let matches = rx.matches(in: text, range: NSRange(text.startIndex..., in: text))
            if matches.isEmpty { return "(0 matches)" }
            return matches.enumerated().map { idx, m in
                let full = Range(m.range, in: text).map { String(text[$0]) } ?? ""
                return "#\(idx + 1): \(full)"
            }.joined(separator: "\n")
        } catch {
            return "Regex error: \(error.localizedDescription)"
        }
    }
}
