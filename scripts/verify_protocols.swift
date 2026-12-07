import Foundation

@main
enum VerifyProtocols {
    static func main() throws {
        let shell = try ShellSyntax.tokenize(#"echo "a|b" | python3 -c 'print("$HOME")' > out"#, environment: ["HOME": "wrong"])
        precondition(shell == [.word("echo"), .word("a|b"), .operation("|"), .word("python3"),
                               .word("-c"), .word("print(\"$HOME\")"), .operation(">"), .word("out")])
        let heredoc = try ShellSyntax.heredoc("cat << 'EOF' > test.py\nprint('$HOME | ;')\nEOF")
        precondition(heredoc?.input == "print('$HOME | ;')\n")
        precondition(tryTokens(heredoc?.header ?? "") == [.word("cat"), .operation(">"), .word("test.py")])

        let events = [
            #"{"choices":[{"delta":{"content":"Hello","tool_calls":[{"index":0,"id":"call_1","function":{"name":"edit_file","arguments":"{\"path\":"}}]}}]}"#,
            #"{"choices":[{"delta":{"content":" world","tool_calls":[{"index":0,"function":{"arguments":"\"app.py\"}"}}]},"finish_reason":"tool_calls"}]}"#
        ]
        var openAI = AgentStreamingTurn()
        for event in events { _ = try openAI.ingest(json(event), gemini: false) }
        let openAIFrame = try openAI.message(gemini: false)
        let openAICalls = try AgentStreamingTurn.calls(in: openAIFrame, gemini: false)
        precondition(openAI.text == "Hello world")
        precondition(openAICalls.first?.id == "call_1" && openAICalls.first?.arguments == #"{"path":"app.py"}"#)

        let geminiEvent = #"{"candidates":[{"content":{"role":"model","parts":[{"text":"private","thought":true},{"functionCall":{"name":"list_files","id":"a1","args":{}},"thoughtSignature":"opaque"}]},"finishReason":"STOP"}]}"#
        var gemini = AgentStreamingTurn()
        _ = try gemini.ingest(json(geminiEvent), gemini: true)
        let frame = try gemini.message(gemini: true)
        let calls = try AgentStreamingTurn.calls(in: frame, gemini: true)
        precondition(gemini.text.isEmpty && calls.first?.id == "a1")
        precondition((frame["parts"] as? [[String: Any]])?.last?["thoughtSignature"] as? String == "opaque")

        let state = AgentCheckpoint(user: ChatMessage(role: .user, content: "check"),
                                    connection: "gemini", pending: Data(geminiEvent.utf8),
                                    executingTool: true)
        let roundTrip = try JSONDecoder().decode(AgentCheckpoint.self, from: JSONEncoder().encode(state))
        precondition(roundTrip.executingTool && roundTrip.pending == state.pending)
        print("Shell quoting and heredoc, OpenAI deltas, Gemini thought signatures, and checkpoint round-trip passed.")
    }

    static func json(_ value: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any] else {
            throw AgentStreamError.invalidResponse
        }
        return object
    }

    static func tryTokens(_ value: String) -> [ShellSyntax.Token] {
        (try? ShellSyntax.tokenize(value)) ?? []
    }
}
