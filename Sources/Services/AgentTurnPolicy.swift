import Foundation

enum AgentTurnPolicy {
    static let strategyInstruction = "When a tool fails twice with the same arguments, change the strategy and verify prerequisites, or ask the user for clarification. Repeating the same call is disabled for this turn."

    static func decode(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentStreamError.invalidResponse
        }
        return object
    }

    static func encode(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
    }

    private static func argumentKey(_ text: String) -> Data {
        let data = Data(text.utf8)
        guard let value = try? decode(data), let canonical = try? encode(value) else { return data }
        return canonical
    }

    static func stopReason(for call: AgentToolInvocation, records: [ToolCallRecord]) -> String? {
        let key = argumentKey(call.arguments)
        var failures = 0
        for record in records.reversed() where record.name == call.name && argumentKey(record.argumentsJSON) == key {
            if record.outcomeUnknown == true {
                return "Execution outcome is unknown after interruption. Verify the current state or ask the user before attempting this operation again."
            }
            if record.succeeded { break }
            failures += 1
        }
        return failures >= 2 ? strategyInstruction : nil
    }

    static func clip(_ text: String, bytes limit: Int) -> String {
        let utf8 = text.utf8
        let size = utf8.count
        guard size > limit else { return text }
        let side = max(0, (limit - 96) / 2)
        var head = utf8.prefix(side)
        var tail = utf8.suffix(side)
        while String.Index(head.endIndex, within: text) == nil { head = head.dropLast() }
        while String.Index(tail.startIndex, within: text) == nil { tail = tail.dropFirst() }
        let omitted = size - head.count - tail.count
        return String(decoding: head, as: UTF8.self) + "\n[\(omitted) bytes omitted]\n" + String(decoding: tail, as: UTF8.self)
    }

    static func diagnostic(_ output: String, succeeded: Bool, exitCode: Int? = nil) -> String {
        let clipped = clip(output, bytes: 8_000)
        let status = exitCode.map { "exit_code=\($0)\n" } ?? ""
        let hint = succeeded ? "" : "\nNext step: inspect the final error and verify inputs before retrying."
        return status + clipped + hint
    }

    static func historyTurns(_ history: [ChatMessage], before user: ChatMessage) -> [[ChatMessage]] {
        var turns: [[ChatMessage]] = []
        var pending: ChatMessage?
        for message in history {
            if message.id == user.id { break }
            guard message.transient != true else { continue }
            if message.role == .user {
                pending = message
            } else if message.role == .assistant, let previous = pending,
                      message.toolCallID == nil || message.toolCallID == previous.id.uuidString {
                turns.append([previous, message])
                pending = nil
            }
        }
        return turns
    }

    static func response(for call: AgentToolInvocation, record: ToolCallRecord, gemini: Bool) -> [String: Any] {
        if gemini {
            var response: [String: Any] = [
                "name": call.name,
                "response": ["output": record.output, "succeeded": record.succeeded]
            ]
            if let id = call.id { response["id"] = id }
            return ["functionResponse": response]
        }
        return ["role": "tool", "tool_call_id": call.id ?? "", "content": record.output]
    }

    static func validateResponses(_ responses: [[String: Any]], against calls: [AgentToolInvocation], gemini: Bool) throws {
        guard responses.count == calls.count else { throw AgentStreamError.invalidCheckpoint }
        for (response, call) in zip(responses, calls) {
            if gemini {
                guard let body = response["functionResponse"] as? [String: Any],
                      body["name"] as? String == call.name, body["id"] as? String == call.id,
                      body["response"] is [String: Any] else { throw AgentStreamError.invalidCheckpoint }
            } else {
                guard response["role"] as? String == "tool", response["tool_call_id"] as? String == call.id,
                      response["content"] is String else { throw AgentStreamError.invalidCheckpoint }
            }
        }
    }

    // Each assistant call and all of its replies stay together, including Gemini signatures.
    static func groups(_ frames: [[String: Any]], gemini: Bool) throws -> [[[String: Any]]] {
        var remaining = frames[...]
        var groups: [[[String: Any]]] = []
        while let frame = remaining.popFirst() {
            guard frame["role"] as? String == (gemini ? "model" : "assistant") else { throw AgentStreamError.invalidCheckpoint }
            let calls = try AgentStreamingTurn.calls(in: frame, gemini: gemini)
            if calls.isEmpty {
                guard remaining.isEmpty else { throw AgentStreamError.invalidCheckpoint }
                groups.append([frame])
            } else if gemini {
                guard let reply = remaining.popFirst(), reply["role"] as? String == "user",
                      let parts = reply["parts"] as? [[String: Any]] else { throw AgentStreamError.invalidCheckpoint }
                try validateResponses(parts, against: calls, gemini: true)
                groups.append([frame, reply])
            } else {
                let replies = Array(remaining.prefix(calls.count))
                try validateResponses(replies, against: calls, gemini: false)
                remaining = remaining.dropFirst(calls.count)
                groups.append([frame] + replies)
            }
        }
        return groups
    }

    static func validate(_ checkpoint: AgentCheckpoint, gemini: Bool, maxSteps: Int) throws {
        guard (0...maxSteps).contains(checkpoint.step), checkpoint.nextTool >= 0,
              checkpoint.responses.count == checkpoint.nextTool else { throw AgentStreamError.invalidCheckpoint }
        let frames = try groups(checkpoint.frames.map(decode), gemini: gemini)
        let batches = try frames.map { try AgentStreamingTurn.calls(in: $0[0], gemini: gemini) }
        let committed = batches.flatMap { $0 }
        guard batches.filter({ !$0.isEmpty }).count == checkpoint.step,
              checkpoint.records.count == committed.count + checkpoint.nextTool,
              zip(committed, checkpoint.records).allSatisfy(matchesRecord)
        else { throw AgentStreamError.invalidCheckpoint }
        guard let pending = checkpoint.pending else {
            guard checkpoint.nextTool == 0, !checkpoint.executingTool else { throw AgentStreamError.invalidCheckpoint }
            return
        }
        let frame = try decode(pending)
        let calls = try AgentStreamingTurn.calls(in: frame, gemini: gemini)
        guard frame["role"] as? String == (gemini ? "model" : "assistant"),
              checkpoint.answer == nil, checkpoint.step < maxSteps, !calls.isEmpty,
              checkpoint.nextTool <= calls.count,
              !checkpoint.executingTool || checkpoint.nextTool < calls.count else { throw AgentStreamError.invalidCheckpoint }
        let savedCalls = Array(calls.prefix(checkpoint.nextTool))
        guard zip(savedCalls, checkpoint.records.dropFirst(committed.count)).allSatisfy(matchesRecord)
        else { throw AgentStreamError.invalidCheckpoint }
        try validateResponses(checkpoint.responses.map(decode), against: savedCalls, gemini: gemini)
    }

    private static func matchesRecord(_ pair: (AgentToolInvocation, ToolCallRecord)) -> Bool {
        pair.0.name == pair.1.name && argumentKey(pair.0.arguments) == argumentKey(pair.1.argumentsJSON)
    }

    static func compact(_ frames: [[String: Any]], gemini: Bool, outputBytes: Int) -> [[String: Any]] {
        frames.map { frame in
            var frame = frame
            if gemini, frame["role"] as? String == "user", let parts = frame["parts"] as? [[String: Any]] {
                frame["parts"] = parts.map { part in
                    var part = part
                    if var reply = part["functionResponse"] as? [String: Any], var body = reply["response"] as? [String: Any],
                       let output = body["output"] as? String {
                        body["output"] = clip(output, bytes: outputBytes)
                        reply["response"] = body
                        part["functionResponse"] = reply
                    }
                    return part
                }
            } else if !gemini, frame["role"] as? String == "tool", let content = frame["content"] as? String {
                frame["content"] = clip(content, bytes: outputBytes)
            }
            return frame
        }
    }

    static func estimatedTokens(_ value: Any) -> Int {
        switch value {
        case let text as String: return (text.utf8.count + 2) / 3 + 2
        case let frames as [Any]: return 2 + frames.reduce(0) { $0 + estimatedTokens($1) }
        case let frame as [String: Any]:
            if frame["inlineData"] != nil || frame["type"] as? String == "image_url" { return 2_500 }
            return 4 + frame.reduce(0) { $0 + estimatedTokens($1.key) + estimatedTokens($1.value) }
        default: return 4
        }
    }

    static func select(older: [[[String: Any]]], active: [[[String: Any]]], user: [String: Any], budget: Int) throws -> [[String: Any]] {
        let newest = active.last ?? []
        var remaining = budget - estimatedTokens(user) - (newest.isEmpty ? 0 : estimatedTokens(newest))
        guard remaining >= 0 else { throw AgentStreamError.contextLimit }
        var selected: [[[String: Any]]] = []
        for group in (older + active.dropLast()).reversed() {
            let cost = estimatedTokens(group)
            guard cost <= remaining else { break }
            selected.append(group)
            remaining -= cost
        }
        let recentCount = min(selected.count, max(0, active.count - 1))
        return selected.dropFirst(recentCount).reversed().flatMap { $0 } + [user]
            + selected.prefix(recentCount).reversed().flatMap { $0 } + newest
    }
}
