import Foundation
#if canImport(SQLite3)
import SQLite3
#endif

@main
enum VerifyProtocols {
    static func main() throws {
        let shell = try ShellSyntax.tokenize(#"echo "a|b" | python3 -c 'print("$HOME")' > out"#, environment: ["HOME": "wrong"])
        precondition(shell == [.word("echo"), .word("a|b"), .operation("|"), .word("python3"),
                               .word("-c"), .word("print(\"$HOME\")"), .operation(">"), .word("out")])
        let heredoc = try ShellSyntax.heredoc("cat << 'EOF' > test.py\nprint('$HOME | ;')\nEOF")
        precondition(heredoc?.input == "print('$HOME | ;')\n")
        let tokens = try ShellSyntax.tokenize(heredoc?.header ?? "")
        precondition(tokens == [.word("cat"), .operation(">"), .word("test.py")])

        try openAI()
        try gemini()
        try policy()
        try secrets()
        try http()
        try machO()
        try zipArchive()
        #if canImport(SQLite3)
        try sqlite()
        print("SQLite read-only, WAL, identifier quoting, query limits and sidecar guards passed.")
        #endif
        print("ZIP writer, shell, SSE, provider tool pairing, retry and checkpoint policy, context budgeting, HTTP headers and Mach-O fixtures passed.")
    }

    private static func openAI() throws {
        let events = [
            #"{"choices":[{"delta":{"role":"assistant","content":null,"tool_calls":null},"finish_reason":null}]}"#,
            #"{"choices":[{"delta":{"content":"Hello","tool_calls":[{"index":1,"id":"call_2","type":"function","function":{"name":"list_files","arguments":"{}"}},{"index":0,"id":"call_1","function":{"name":"edit_","arguments":"{\"path\":"}}]}}]}"#,
            #"{"choices":[{"delta":{"content":" world","tool_calls":[{"index":0,"function":{"name":"file","arguments":"\"app.py\"}"}}]},"finish_reason":"tool_calls"}]}"#,
            #"{"choices":[],"usage":{"completion_tokens":42}}"#,
            "[DONE]"
        ]
        var decoder = AgentSSEDecoder()
        var turn = AgentStreamingTurn()
        let wire = "\u{FEFF}: heartbeat\r\n" + events.map { "data: " + $0 + "\r\n\r\n" }.joined()
        for byte in wire.utf8 {
            guard let payload = try decoder.feed(byte) else { continue }
            if payload == "[DONE]" { turn.markDone(); continue }
            _ = try turn.ingest(json(payload), gemini: false)
        }
        let frame = try turn.message(gemini: false)
        let calls = try AgentStreamingTurn.calls(in: frame, gemini: false)
        precondition(turn.text == "Hello world" && calls.map(\.id) == ["call_1", "call_2"])
        precondition(calls[0].name == "edit_file" && calls[0].arguments == #"{"path":"app.py"}"#)

        var interrupted = AgentStreamingTurn()
        _ = try interrupted.ingest(json(events[1]), gemini: false)
        rejects { _ = try interrupted.message(gemini: false) }
        interrupted.markDone()
        rejects { _ = try interrupted.message(gemini: false) }
        var filtered = AgentStreamingTurn()
        rejects { _ = try filtered.ingest(json(#"{"choices":[{"finish_reason":"content_filter"}]}"#), gemini: false) }
        var compatible = AgentStreamingTurn()
        _ = try compatible.ingest(json(#"{"choices":[{"delta":{"content":"ok"}}]}"#), gemini: false)
        compatible.markDone()
        let answer = try compatible.message(gemini: false)
        precondition(answer["content"] as? String == "ok")

        var multiline = AgentSSEDecoder()
        let parts = try "data: {\rdata: \"ok\":true}\r\r".utf8.compactMap { try multiline.feed($0) }
        precondition(parts == ["{\n\"ok\":true}"])
    }

    private static func gemini() throws {
        let event = #"{"candidates":[{"content":{"parts":[{"text":"private","thought":true,"thoughtSignature":"reasoning"},{"functionCall":{"name":"list_files","id":"a1","args":{}},"thoughtSignature":"opaque"},{"functionCall":{"name":"list_files","id":"a2","args":{"dir":"src"}}}]},"finishReason":"STOP"}]}"#
        var turn = AgentStreamingTurn()
        _ = try turn.ingest(json(event), gemini: true)
        let frame = try turn.message(gemini: true)
        let calls = try AgentStreamingTurn.calls(in: frame, gemini: true)
        precondition(turn.text.isEmpty && calls.map(\.id) == ["a1", "a2"])
        let modelParts = frame["parts"] as? [[String: Any]]
        precondition(modelParts?[0]["thoughtSignature"] as? String == "reasoning")
        precondition(modelParts?[1]["thoughtSignature"] as? String == "opaque")
        let record = ToolCallRecord(id: "local1", name: "list_files", argumentsJSON: "{}", output: "ok", succeeded: true, durationMs: 1)
        let response = AgentTurnPolicy.response(for: calls[0], record: record, gemini: true)
        var state = AgentCheckpoint(user: .init(role: .user, content: "check"), connection: "gemini",
                                    records: [record], pending: try AgentTurnPolicy.encode(frame),
                                    nextTool: 1, executingTool: true, responses: [try AgentTurnPolicy.encode(response)])
        let roundTrip = try JSONDecoder().decode(AgentCheckpoint.self, from: JSONEncoder().encode(state))
        try AgentTurnPolicy.validate(roundTrip, gemini: true, maxSteps: 6)
        precondition(roundTrip.executingTool && roundTrip.nextTool == 1)
        state.responses = [try AgentTurnPolicy.encode(AgentTurnPolicy.response(for: calls[1], record: record, gemini: true))]
        rejects { try AgentTurnPolicy.validate(state, gemini: true, maxSteps: 6) }
        let history = [frame, ["role": "user", "parts": [response, AgentTurnPolicy.response(for: calls[1], record: record, gemini: true)]]]
        let groups = try AgentTurnPolicy.groups(history, gemini: true)
        precondition(groups.count == 1 && groups[0].count == 2)
        var blocked = AgentStreamingTurn()
        rejects { _ = try blocked.ingest(json(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#), gemini: true) }
        for reason in ["SAFETY", "MALFORMED_FUNCTION_CALL", "UNEXPECTED_TOOL_CALL", "RECITATION", "CONTINUATION"] {
            var abnormal = AgentStreamingTurn()
            rejects { _ = try abnormal.ingest(json("{\"candidates\":[{\"finishReason\":\"\(reason)\"}]}"), gemini: true) }
        }
        var capped = AgentStreamingTurn()
        _ = try capped.ingest(json(event.replacingOccurrences(of: "STOP", with: "MAX_TOKENS")), gemini: true)
        rejects { _ = try capped.message(gemini: true) }
    }

    private static func policy() throws {
        let call = AgentToolInvocation(id: "test", name: "sh", arguments: #"{"a":1,"b":"x"}"#)
        let other = AgentToolInvocation(id: "another", name: "sh", arguments: #"{"a":2,"b":"x"}"#)
        var failure = ToolCallRecord(id: "1", name: "sh", argumentsJSON: #"{ "b":"x", "a":1 }"#,
                                     output: "failure", succeeded: false, durationMs: 1)
        precondition(AgentTurnPolicy.stopReason(for: call, records: [failure]) == nil)
        precondition(AgentTurnPolicy.stopReason(for: call, records: [failure, failure]) != nil)
        precondition(AgentTurnPolicy.stopReason(for: other, records: [failure, failure]) == nil)
        failure.outcomeUnknown = true
        precondition(AgentTurnPolicy.stopReason(for: call, records: [failure])?.contains("unknown") == true)
        let log = "START\n" + String(repeating: "giữa🙂\n", count: 9_000) + "\nValueError: final exception"
        let clipped = AgentTurnPolicy.diagnostic(log, succeeded: false, exitCode: 7)
        precondition(clipped.utf8.count <= 8_200 && clipped.contains("START") && clipped.contains("ValueError: final exception"))
        precondition(clipped.hasPrefix("exit_code=7") && clipped.contains("bytes omitted") && !clipped.contains("�"))

        let calls: [[String: Any]] = [["id": "test", "type": "function", "function": ["name": "sh", "arguments": call.arguments]]]
        let request: [String: Any] = ["role": "assistant", "tool_calls": calls, "content": NSNull()]
        let reply: [String: Any] = ["role": "tool", "tool_call_id": "test", "content": log]
        let groups = try AgentTurnPolicy.groups([request, reply], gemini: false)
        rejects { _ = try AgentTurnPolicy.groups([reply], gemini: false) }
        rejects { _ = try AgentTurnPolicy.groups([request], gemini: false) }
        let active = groups.map { AgentTurnPolicy.compact($0, gemini: false, outputBytes: 600) }
        let user = ["role": "user", "content": "today"]
        let history: [[[String: Any]]] = [[["role": "user", "content": String(repeating: "x", count: 9_000)], ["role": "assistant", "content": "old"]]]
        let selected = try AgentTurnPolicy.select(older: history, active: active, user: user, budget: 400)
        precondition(selected.count == 3 && selected[2]["tool_call_id"] as? String == "test")
        precondition((selected[2]["content"] as? String)?.hasSuffix("ValueError: final exception") == true)
        let combined = try AgentTurnPolicy.select(older: [], active: active + active, user: user, budget: 900)
        precondition(combined.count == 5)
        rejects { _ = try AgentTurnPolicy.select(older: [], active: active + active, user: user, budget: 400) }
        rejects { _ = try AgentTurnPolicy.select(older: history, active: active, user: user, budget: 2) }

        // Retry-After: delta-seconds and HTTP-date.
        precondition(AgentRetryPolicy.retryAfterSeconds("12") == 12)
        precondition(AgentRetryPolicy.retryAfterSeconds("0") == 0)
        precondition(AgentRetryPolicy.retryAfterSeconds(nil) == nil)
        precondition(AgentRetryPolicy.retryAfterSeconds("not a date") == nil)
        let now = Date(timeIntervalSince1970: 1_700_000_580) // 2023-11-14T22:23:00Z
        precondition(AgentRetryPolicy.retryAfterSeconds("Tue, 14 Nov 2023 22:23:20 GMT", now: now) == 20)
        // Provider error mapping keeps the cause and suggests an action.
        precondition(AgentStreamError.providerFailure(["code": "invalid_api_key"]).contains("API key"))
        precondition(AgentStreamError.providerFailure(["status": "RESOURCE_EXHAUSTED"]).contains("hạn mức"))
        precondition(AgentStreamError.providerFailure(["type": "model_not_found"]).contains("Model"))
        precondition(AgentStreamError.providerFailure(["message": "boom"]) == "boom")

        let prior = ChatMessage(role: .user, content: "before")
        var transient = ChatMessage(role: .assistant, content: "try again")
        transient.transient = true
        let done = ChatMessage(role: .assistant, content: "done", toolCallID: prior.id.uuidString)
        let current = ChatMessage(role: .user, content: "current")
        let turns = AgentTurnPolicy.historyTurns([prior, transient, done, current, done], before: current)
        precondition(turns == [[prior, done]])
    }

    private static func secrets() throws {
        let openAI = "key sk-abcdefghijklmnop1234 and more"
        precondition(SecretRedactor.redact(openAI).contains("[REDACTED_API_KEY]"))
        precondition(!SecretRedactor.redact(openAI).contains("sk-abcdefghijklmnop1234"))
        let gemini = "AIza" + String(repeating: "a", count: 35)
        precondition(!SecretRedactor.redact(gemini).contains("AIza"))
        let header = "Authorization: Bearer abcdefghijklmnop1234"
        precondition(SecretRedactor.redact(header).contains("Bearer [REDACTED_TOKEN]"))
        let json = #"{"api_key":"sk-abcdefghijklmnop1234"}"#
        let redactedJSON = SecretRedactor.redact(json)
        precondition(redactedJSON.contains("[REDACTED_API_KEY]") && !redactedJSON.contains("sk-abcdefghijklmnop1234"))
        precondition(SecretRedactor.redact("Xin chào") == "Xin chào")
        precondition(SecretRedactor.redact("") == "")
    }

    private static func http() throws {
        let allowed: Set<String> = ["127.0.0.1:8080"]
        func parse(_ text: String) throws -> HTTPStaticRequest {
            try HTTPStaticRequest.parse(Data(text.utf8), authorities: allowed)
        }
        let request = try parse("HEAD /dir/a%20b/?q=1 HTTP/1.1\r\nHost: 127.0.0.1:8080\r\nAccept: */*")
        precondition(request.method == "HEAD" && request.hasTrailingSlash && request.segments == ["dir", "a b"])
        for path in ["/%2e%2e/private", "/dir%2fsecret", "/a%00b", "/.agentgit", "//other", "/a%ZZ"] {
            rejects { _ = try parse("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:8080") }
        }
        rejects { _ = try parse("GET / HTTP/1.1\r\nHost: another.example:8080") }
        rejects { _ = try parse("GET / HTTP/1.1") }
        rejects { _ = try parse("GET / HTTP/1.1\r\nHost: 127.0.0.1:8080\r\nTransfer-Encoding: chunked") }
        var header = HTTPHeaderReader()
        guard case .more = header.feed(Data("GET / HTTP/1.1\r\nHo".utf8), complete: false),
              case .more = header.feed(Data("st: 127.0.0.1:8080\r".utf8), complete: false),
              case .header(let joined) = header.feed(Data("\n\r\n".utf8), complete: false) else {
            preconditionFailure("Fragmented TCP request was discarded")
        }
        let assembled = try HTTPStaticRequest.parse(joined, authorities: allowed)
        precondition(assembled.method == "GET" && assembled.segments.isEmpty)
        var incomplete = HTTPHeaderReader()
        guard case .reject(400, true) = incomplete.feed(Data("HEAD /".utf8), complete: true) else {
            preconditionFailure("Incomplete header accepted")
        }
        var oversized = HTTPHeaderReader()
        guard case .reject(431, false) = oversized.feed(Data(repeating: 88, count: HTTPStaticRequest.headerLimit), complete: false) else {
            preconditionFailure("Oversized header accepted")
        }
        precondition(WebPackageInstaller.source(for: "@scope/example@1.2.3/dist/style.css")?.host == "cdn.jsdelivr.net")
        for url in ["https://other.example/file.js", "../../pkg", "test%2Fabc", "react?foo", "react\n"] {
            precondition(WebPackageInstaller.source(for: url) == nil)
        }
        precondition(WebSearchParser.normalizeInputToURL("apple.com")?.absoluteString == "https://apple.com")
        precondition(WebSearchParser.normalizeInputToURL("swift programming")?.host == "duckduckgo.com")
        let ddgHTML = #"<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fdocs">Example &amp; Docs</a><a class="result__snippet">Fast iOS guide</a>"#
        let parsedSearch = WebSearchParser.parseDuckDuckGoHTML(ddgHTML)
        precondition(parsedSearch.count == 1 && parsedSearch[0].url == "https://example.org/docs" && parsedSearch[0].title == "Example & Docs" && parsedSearch[0].snippet == "Fast iOS guide")
        let page = WebSearchParser.extractReadablePage(html: "<html><head><title>Hello</title><script>evil()</script></head><body><p>Body &amp; Text</p><a href=\"/sub\">Link</a></body></html>", baseURL: URL(string: "https://example.org")!)
        precondition(page.title == "Hello" && !page.text.contains("evil") && page.text.contains("Body & Text") && page.links == ["https://example.org/sub"])
    }

    private static func machO() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func inspect(_ data: Data) throws -> MachOSummary? {
            try data.write(to: file)
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            return try MachOInspector.inspect(handle)
        }
        let header: [UInt32] = [0xfeedfacf, 0x0100000c, 0, 2, 0, 0, 0, 0]
        func bytes(_ words: [UInt32]) -> Data { words.reduce(into: Data()) { out, word in
            var le = word.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        } }
        let valid = try inspect(bytes(header))
        precondition(valid?.architectures == ["arm64"] && valid?.hasCodeSignature == false)
        let malformed = bytes(Array(header.prefix(4)) + [1, 8, 0, 0] + [0xc, 8])
        let rejected = try inspect(malformed)
        precondition(rejected == nil)
        let maliciousFat64 = Data([0xca, 0xfe, 0xba, 0xbf, 0, 0, 0, 1] + Array(repeating: 255, count: 32))
        let rejectedFat = try inspect(maliciousFat64)
        precondition(rejectedFat == nil)
        for size in 0..<malformed.count {
            let truncated = try inspect(malformed.prefix(size))
            precondition(truncated == nil)
        }
    }

    #if canImport(SQLite3)
    private static func sqlite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("document #1.sqlite")
        var connection: OpaquePointer?
        precondition(sqlite3_open(url.path, &connection) == SQLITE_OK)
        defer { if let connection { sqlite3_close(connection) } }
        let fixture = #"PRAGMA journal_mode=WAL; CREATE TABLE "a""b" (n INTEGER); INSERT INTO "a""b" VALUES (42);"#
        precondition(sqlite3_exec(connection, fixture, nil, nil, nil) == SQLITE_OK)
        let tables = SQLiteInspector.tables(url: url)
        precondition(tables.rows == [["a\"b"]], tables.error ?? "Wrong schema")
        let result = SQLiteInspector.query(url: url, sql: #"SELECT n, n FROM "a""b""#)
        precondition(result.rows == [["42", "42"]], result.error ?? "Wrong result")
        let checkpointed = directory.appendingPathComponent("checkpointed.sqlite")
        var plain: OpaquePointer?
        precondition(sqlite3_open(checkpointed.path, &plain) == SQLITE_OK)
        precondition(sqlite3_exec(plain, "CREATE TABLE t (n); INSERT INTO t VALUES (3);", nil, nil, nil) == SQLITE_OK)
        precondition(sqlite3_close(plain) == SQLITE_OK)
        precondition(SQLiteInspector.query(url: checkpointed, sql: "SELECT n FROM t").rows == [["3"]])
        for sql in ["ATTACH DATABASE ':memory:' AS extra", #"DELETE FROM "a""b""#, "PRAGMA query_only = OFF", "SELECT 1; SELECT 2", "SELECT load_extension('anything')"] {
            precondition(SQLiteInspector.query(url: url, sql: sql).error != nil, sql)
        }
        let recursive = "WITH RECURSIVE r(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM r) SELECT count(*) FROM r"
        precondition(SQLiteInspector.query(url: url, sql: recursive).error != nil)
        let link = URL(fileURLWithPath: url.path + "-journal")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        precondition(SQLiteInspector.tables(url: url).error != nil)
    }
    #endif

    private static func zipArchive() throws {
        precondition(ZipArchive.crc32(Data("123456789".utf8)) == 0xCBF43926)
        let entries = [
            ZipArchive.Entry(path: "telemetry.json", data: Data("{\"ok\":true}".utf8), modified: Date(timeIntervalSince1970: 1_700_000_000)),
            ZipArchive.Entry(path: "crash/signal-crash.log", data: Data("signal=11".utf8), modified: Date())
        ]
        let archive = try ZipArchive.build(entries: entries)
        precondition(archive.count > 100)
        precondition(archive.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))
        let bytes = [UInt8](archive)
        func u32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) |
            (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
        }
        func u16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        // Locate the End Of Central Directory record at the tail.
        let eocd = archive.count - 22
        precondition(u32(eocd) == 0x06054B50)
        precondition(u16(eocd + 10) == UInt16(entries.count))
        let centralOffset = Int(u32(eocd + 16))
        precondition(u32(centralOffset) == 0x02014B50)
        precondition(u16(centralOffset + 28) == UInt16(entries[0].path.utf8.count))
        let firstLocalOffset = Int(u32(centralOffset + 42))
        precondition(u32(firstLocalOffset) == 0x04034B50)
        precondition(u32(firstLocalOffset + 14) == ZipArchive.crc32(entries[0].data))
        let nameLength = Int(u16(firstLocalOffset + 26))
        let name = String(decoding: bytes[(firstLocalOffset + 30)..<(firstLocalOffset + 30 + nameLength)], as: UTF8.self)
        precondition(name == "telemetry.json")
    }

    private static func json(_ value: String) throws -> [String: Any] {
        try AgentTurnPolicy.decode(Data(value.utf8))
    }

    private static func rejects(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Expected operation to fail")
        } catch {}
    }
}
