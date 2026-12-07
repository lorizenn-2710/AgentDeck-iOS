import Foundation
import Network
import Darwin
import Combine

struct HTTPServerLogEntry: Identifiable, Equatable, Sendable {
    let id = UUID()
    let timestamp = Date()
    let method: String
    let path: String
    let status: Int
}

@MainActor
final class WebDevServerService: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var port: UInt16 = 8080
    @Published private(set) var servedRelativeDir: String = ""
    @Published private(set) var statusMessage = "Stopped"
    @Published private(set) var logs: [HTTPServerLogEntry] = []
    @Published private(set) var lanURLString: String?

    private let workspace: WorkspaceStore
    private let audit: AuditLogger
    private var worker: StaticHTTPServer?
    private var generation = UUID()

    init(workspace: WorkspaceStore, audit: AuditLogger) {
        self.workspace = workspace
        self.audit = audit
    }

    var localURLString: String { "http://127.0.0.1:\(port)" }

    @discardableResult
    func start(relativeDir: String = "", port desiredPort: UInt16 = 8080, exposeOnLAN: Bool = false) -> Bool {
        guard !isStarting, !isRunning else {
            statusMessage = "Stop the current server before changing its configuration."
            return false
        }
        guard desiredPort != 0, let endpointPort = NWEndpoint.Port(rawValue: desiredPort) else {
            statusMessage = "Enter a port between 1 and 65535."
            return false
        }
        let lan = exposeOnLAN ? Self.wifiIPAddress() : nil
        guard !exposeOnLAN || lan != nil else {
            statusMessage = "Join a Wi-Fi network before enabling LAN access."
            return false
        }

        do {
            let root = try workspace.resolveWorkspacePath(relativeDir)
            let base = workspace.filesRootURL.standardizedFileURL
            let suffix = root.path.dropFirst(base.path.count)
            let token = UUID()
            let next = try StaticHTTPServer(
                workspace: base, directory: suffix.split(separator: "/").map(String.init),
                port: endpointPort, hosts: ["127.0.0.1"] + (lan.map { [$0] } ?? [])
            ) { [weak self] event in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    switch event {
                    case .ready:
                        self.isStarting = false
                        self.isRunning = true
                        self.lanURLString = lan.map { "http://\($0):\(desiredPort)" }
                        self.statusMessage = "Serving \(self.lanURLString ?? self.localURLString)"
                        self.audit.log(.system, "Web server started", detail: self.statusMessage)
                    case .failed(let reason):
                        self.stop()
                        self.statusMessage = reason
                        self.audit.log(.system, "Web server failed", detail: reason, isError: true)
                    case .request(let entry):
                        self.logs.insert(entry, at: 0)
                        if self.logs.count > 80 { self.logs.removeLast() }
                    }
                }
            }
            generation = token
            port = desiredPort
            servedRelativeDir = relativeDir
            worker = next
            isStarting = true
            statusMessage = "Starting HTTP server…"
            next.start()
            return true
        } catch {
            statusMessage = "Unable to start HTTP server: \(error.localizedDescription)"
            return false
        }
    }

    func startAndWait(relativeDir: String, port: UInt16) async -> (String, Bool) {
        guard start(relativeDir: relativeDir, port: port) else { return (statusMessage, false) }
        let token = generation
        do {
            for _ in 0..<100 {
                try Task.checkCancellation()
                if generation != token || !isStarting { return (statusMessage, generation == token && isRunning) }
                try await Task.sleep(for: .milliseconds(50))
            }
            if generation == token { stop() }
            return ("The listener did not become ready within five seconds.", false)
        } catch {
            if generation == token { stop() }
            return ("Web server startup cancelled.", false)
        }
    }

    func stop() {
        let wasRunning = isRunning
        generation = UUID()
        worker?.stop()
        worker = nil
        isStarting = false
        isRunning = false
        lanURLString = nil
        statusMessage = "Stopped"
        if wasRunning { audit.log(.system, "Web server stopped", detail: "port \(port)") }
    }

    func clearLogs() { logs.removeAll() }

    func scaffoldStarterWebProject(in relativeDir: String = "web-demo") throws -> String {
        let dir = relativeDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "web-demo" : relativeDir
        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>AgentDeck Web Studio</title>
          <link rel="stylesheet" href="style.css" />
        </head>
        <body>
          <main class="card">
            <span class="badge">LIVE ON iOS 27</span>
            <h1>AgentDeck Web Studio</h1>
            <p>Edit <code>index.html</code>, <code>style.css</code>, or <code>app.js</code> directly in Files, or ask <strong>Codex / AGY</strong> to build full web apps.</p>
            <div class="row">
              <button id="pingBtn">Test JS Console</button>
              <button id="themeBtn" class="ghost">Toggle Accent</button>
            </div>
            <pre id="out">Ready.</pre>
          </main>
          <script src="app.js"></script>
        </body>
        </html>
        """
        let css = """
        :root { --bg: #080b10; --card: #121824; --accent: #34d399; --text: #f3f6fc; }
        * { box-sizing: border-box; }
        body {
          margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 20px;
          background: radial-gradient(circle at top, #132033, var(--bg) 60%);
          color: var(--text); font: 15px/1.5 -apple-system, BlinkMacSystemFont, sans-serif;
        }
        .card {
          width: min(480px, 100%); background: var(--card); border: 1px solid rgba(255,255,255,0.09);
          border-radius: 20px; padding: 24px; box-shadow: 0 24px 48px rgba(0,0,0,0.45);
        }
        .badge {
          display: inline-block; font: 700 11px ui-monospace, monospace; letter-spacing: 0.08em;
          color: #04130d; background: var(--accent); padding: 4px 10px; border-radius: 999px;
        }
        h1 { margin: 14px 0 8px; font-size: 24px; }
        p { color: #94a3b8; margin: 0 0 18px; }
        .row { display: flex; gap: 10px; flex-wrap: wrap; }
        button {
          border: 0; border-radius: 10px; padding: 10px 14px; font-weight: 600; cursor: pointer;
          background: var(--accent); color: #05130d;
        }
        button.ghost { background: rgba(255,255,255,0.08); color: var(--text); }
        pre {
          margin: 16px 0 0; padding: 12px; border-radius: 12px; background: #06080d;
          font: 12px/1.5 ui-monospace, monospace; color: var(--accent); overflow-x: auto;
        }
        """
        let js = """
        const out = document.getElementById('out');
        let count = 0;
        const accents = ['#34d399', '#38bdf8', '#fbbf24', '#c084fc'];
        document.getElementById('pingBtn').addEventListener('click', () => {
          count += 1;
          const msg = `Click #${count} at ${new Date().toLocaleTimeString()}`;
          out.textContent = msg;
          console.log('[WebStudio]', msg);
        });
        document.getElementById('themeBtn').addEventListener('click', () => {
          const next = accents[count % accents.length];
          document.documentElement.style.setProperty('--accent', next);
          count += 1;
          console.log('[WebStudio] Accent ->', next);
        });
        console.log('[WebStudio] Loaded successfully.');
        """
        try workspace.writeFile("\(dir)/index.html", content: html)
        try workspace.writeFile("\(dir)/style.css", content: css)
        try workspace.writeFile("\(dir)/app.js", content: js)
        return "\(dir)/index.html"
    }

    static func wifiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let addr = interface.ifa_addr else { continue }
            let addrFamily = addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
                    let ip = String(cString: hostname)
                    if !ip.isEmpty && ip != "127.0.0.1" {
                        address = ip
                        break
                    }
                }
            }
        }
        return address
    }
}

/// Mutable state is confined to queue. The served directory is held by descriptor.
private final class StaticHTTPServer: @unchecked Sendable {
    enum Event: Sendable {
        case ready
        case failed(String)
        case request(HTTPServerLogEntry)
    }

    private let queue = DispatchQueue(label: "com.astrix.agentdeck.webserver", qos: .utility)
    private let root: Int32
    private let listeners: [NWListener]
    private let emit: @Sendable (Event) -> Void
    private var connections: [UUID: NWConnection] = [:]
    private var ready = Set<Int>()
    private var stopped = false

    init(workspace: URL, directory: [String], port: NWEndpoint.Port, hosts: [String],
         emit: @escaping @Sendable (Event) -> Void) throws {
        let listeners = try hosts.map { host in
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: port)
            return try NWListener(using: parameters)
        }
        let base = open(workspace.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard base >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(base) }
        guard let root = Self.openPath(directory, from: base, requireDirectory: true) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        self.root = root
        self.listeners = listeners
        self.emit = emit
        for (index, listener) in listeners.enumerated() {
            let host = hosts[index]
            var accepted = Set(["\(host):\(port.rawValue)"])
            if host == "127.0.0.1" { accepted.insert("localhost:\(port.rawValue)") }
            if port.rawValue == 80 {
                accepted.insert(host)
                if host == "127.0.0.1" { accepted.insert("localhost") }
            }
            let authorities = accepted
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, !self.stopped else { return }
                switch state {
                case .ready:
                    self.ready.insert(index)
                    if self.ready.count == self.listeners.count { self.emit(.ready) }
                case .failed(let error), .waiting(let error):
                    self.emit(.failed(error.localizedDescription))
                    self.shutdown()
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, !self.stopped, self.connections.count < 16 else {
                    connection.cancel()
                    return
                }
                self.accept(connection, authorities: authorities)
            }
        }
    }

    deinit { close(root) }

    func start() { queue.async { for listener in self.listeners { listener.start(queue: self.queue) } } }
    func stop() { queue.async { self.shutdown() } }

    private func shutdown() {
        guard !stopped else { return }
        stopped = true
        for listener in listeners { listener.cancel() }
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection, authorities: Set<String>) {
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled, .waiting: self?.finish(id)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { [weak self] in self?.finish(id) }
        receive(id, authorities: authorities, reader: HTTPHeaderReader())
    }

    private func finish(_ id: UUID) { connections.removeValue(forKey: id)?.cancel() }

    private func receive(_ id: UUID, authorities: Set<String>, reader: HTTPHeaderReader) {
        guard let connection = connections[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { [weak self] data, _, complete, error in
            guard let self, self.connections[id] != nil else { return }
            guard error == nil else { self.finish(id); return }
            var reader = reader
            switch reader.feed(data, complete: complete) {
            case .header(let rawHeader):
                do {
                    let request = try HTTPStaticRequest.parse(rawHeader, authorities: authorities)
                    self.serve(id, request: request)
                } catch {
                    let code = (error as? HTTPStaticRequest.Rejection)?.rawValue ?? 400
                    self.respond(id, code: code, headOnly: rawHeader.starts(with: "HEAD ".utf8))
                }
            case .reject(let code, let headOnly): self.respond(id, code: code, headOnly: headOnly)
            case .closed: self.finish(id)
            case .more: self.receive(id, authorities: authorities, reader: reader)
            }
        }
    }

    private static func openPath(_ segments: [String], from root: Int32, requireDirectory: Bool = false) -> Int32? {
        var parent = dup(root)
        guard parent >= 0 else { return nil }
        for (index, segment) in segments.enumerated() {
            let directory = requireDirectory || index + 1 < segments.count
            let next = openat(parent, segment, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC | (directory ? O_DIRECTORY : 0))
            close(parent)
            guard next >= 0 else { return nil }
            parent = next
        }
        return parent
    }

    private func serve(_ id: UUID, request: HTTPStaticRequest) {
        let head = request.method == "HEAD"
        guard let fd = Self.openPath(request.segments, from: root) else {
            respond(id, code: 404, headOnly: head, request: request)
            return
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { respond(id, code: 404, headOnly: head, request: request); return }
        switch UInt32(info.st_mode) & UInt32(S_IFMT) {
        case UInt32(S_IFDIR):
            if !request.hasTrailingSlash {
                respond(id, code: 301, location: request.encodedPath + "/", headOnly: head, request: request)
                return
            }
            if let index = Self.openPath(["index.html"], from: fd) {
                defer { close(index) }
                serveFile(id, fd: index, extension: "html", request: request)
            } else {
                let body = Data(directoryListing(fd: fd, request: request).utf8)
                respond(id, code: 200, mime: "text/html; charset=utf-8", body: body, headOnly: head, request: request)
            }
        case UInt32(S_IFREG):
            let ext = request.segments.last.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
            serveFile(id, fd: fd, extension: ext, request: request)
        default: respond(id, code: 404, headOnly: head, request: request)
        }
    }

    private func serveFile(_ id: UUID, fd: Int32, extension ext: String, request: HTTPStaticRequest) {
        let head = request.method == "HEAD"
        var info = stat()
        guard fstat(fd, &info) == 0, UInt32(info.st_mode) & UInt32(S_IFMT) == UInt32(S_IFREG), info.st_size >= 0 else {
            respond(id, code: 404, headOnly: head, request: request)
            return
        }
        guard info.st_size <= 16 * 1_024 * 1_024 else {
            respond(id, code: 413, headOnly: head, request: request)
            return
        }
        let length = Int(info.st_size)
        let mime = Self.mimeType(for: ext)
        if head || length == 0 {
            respond(id, code: 200, mime: mime, body: Data(), length: length, headOnly: head, request: request)
            return
        }
        let file = dup(fd)
        guard file >= 0, let connection = connections[id] else {
            if file >= 0 { close(file) }
            respond(id, code: 500, headOnly: head, request: request)
            return
        }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        emit(.request(HTTPServerLogEntry(method: request.method, path: request.path, status: 200)))
        connection.send(content: responseHeader(code: 200, mime: mime, length: length), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.finish(id) }
            else { self?.sendFile(id, handle: handle, remaining: length) }
        })
    }

    private func sendFile(_ id: UUID, handle: FileHandle, remaining: Int) {
        guard let connection = connections[id] else { return }
        guard let bytes = try? handle.read(upToCount: min(65_536, remaining)), !bytes.isEmpty else {
            finish(id)
            return
        }
        let left = remaining - bytes.count
        connection.send(content: bytes, contentContext: left == 0 ? .finalMessage : .defaultMessage, isComplete: true,
                        completion: .contentProcessed { [weak self] error in
            if error != nil || left == 0 { self?.finish(id) }
            else { self?.sendFile(id, handle: handle, remaining: left) }
        })
    }

    private func respond(_ id: UUID, code: Int, mime: String = "text/plain; charset=utf-8", body: Data? = nil,
                         length: Int? = nil, location: String? = nil, headOnly: Bool, request: HTTPStaticRequest? = nil) {
        guard let connection = connections[id] else { return }
        let data = body ?? Data(Self.reason(code).utf8)
        var payload = responseHeader(code: code, mime: mime, length: length ?? data.count, location: location)
        if !headOnly { payload.append(data) }
        if let request { emit(.request(HTTPServerLogEntry(method: request.method, path: request.path, status: code))) }
        connection.send(content: payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.finish(id)
        })
    }

    private func responseHeader(code: Int, mime: String, length: Int, location: String? = nil) -> Data {
        var header = "HTTP/1.1 \(code) \(Self.reason(code))\r\nContent-Type: \(mime)\r\nContent-Length: \(length)\r\n"
        header += "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n"
        if code == 405 { header += "Allow: GET, HEAD\r\n" }
        if let location { header += "Location: \(location)\r\n" }
        return Data((header + "\r\n").utf8)
    }

    private static func reason(_ code: Int) -> String {
        let reasons = [200: "OK", 301: "Moved Permanently", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
                       405: "Method Not Allowed", 413: "Content Too Large", 431: "Request Header Fields Too Large",
                       500: "Internal Server Error"]
        return reasons[code] ?? "Error"
    }

    private func directoryListing(fd: Int32, request: HTTPStaticRequest) -> String {
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        // Open a new description so readdir never changes the retained root's file offset.
        let listing = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard listing >= 0 else { return "" }
        guard let stream = fdopendir(listing) else { close(listing); return "" }
        defer { closedir(stream) }
        var rows: [String] = []
        while rows.count < 500, let entry = readdir(stream) {
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8)
            }
            guard let name, !name.hasPrefix(".") else { continue }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            let kind = UInt32(info.st_mode) & UInt32(S_IFMT)
            guard kind == UInt32(S_IFDIR) || kind == UInt32(S_IFREG) else { continue }
            let suffix = kind == UInt32(S_IFDIR) ? "/" : ""
            rows.append("<li><a href=\"./\(HTTPStaticRequest.encodeSegment(name))\(suffix)\">\(escaped(name))\(suffix)</a></li>")
        }
        return "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'><title>Index</title><h1>\(escaped(request.path))</h1><ul>\(rows.sorted().joined())</ul>"
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "wasm": return "application/wasm"
        case "pdf": return "application/pdf"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        case "xml", "plist": return "application/xml; charset=utf-8"
        default: return "text/plain; charset=utf-8"
        }
    }

}
