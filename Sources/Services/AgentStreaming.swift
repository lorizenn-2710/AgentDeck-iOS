import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum AgentStreamError: LocalizedError {
    case invalidResponse
    case http(Int, TimeInterval?)
    case interruptedStream
    case providerStopped(String)
    case contextLimit
    case invalidCheckpoint

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "Provider response could not be decoded."
        case .http(let status, _): return "Provider returned HTTP \(status)."
        case .interruptedStream: return "Provider stream ended before the model finished."
        case .providerStopped(let reason): return "Provider stopped generation (\(reason))."
        case .contextLimit: return "This turn exceeds the context budget. Shorten the prompt, tool arguments, or attachments."
        case .invalidCheckpoint: return "The saved turn has inconsistent tool responses. Discard it to start a new turn."
        }
    }
}

struct AgentSSEDecoder {
    private var line = Data()
    private var fields: [String] = []
    private var skipLF = false
    private var firstLine = true
    private var size = 0

    mutating func feed(_ byte: UInt8) throws -> String? {
        size += 1
        guard size <= 8_000_000 else { throw AgentStreamError.invalidResponse }
        if skipLF {
            skipLF = false
            if byte == 10 { return nil }
        }
        guard byte == 13 || byte == 10 else {
            line.append(byte)
            return nil
        }
        skipLF = byte == 13
        guard var value = String(data: line, encoding: .utf8) else { throw AgentStreamError.invalidResponse }
        line.removeAll(keepingCapacity: true)
        if firstLine {
            firstLine = false
            if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        }
        if value.isEmpty && !fields.isEmpty {
            let event = fields.joined(separator: "\n")
            fields.removeAll(keepingCapacity: true)
            return event
        }
        if value == "data" || value.hasPrefix("data:") {
            let field = value.dropFirst(5)
            fields.append(String(field.first == " " ? field.dropFirst() : field))
        }
        return nil
    }
}

struct AgentToolInvocation {
    let id: String?
    let name: String
    let arguments: String
}

struct AgentStreamingTurn {
    private var parts: [[String: Any]] = []
    private var openAICalls: [Int: [String: Any]] = [:]
    private(set) var text = ""
    private var finishReason: String?
    private var done = false
    var finished: Bool { finishReason != nil || done }
    var reachedTokenLimit: Bool { finishReason == "MAX_TOKENS" || finishReason == "length" }

    mutating func markDone() { done = true }

    mutating func ingest(_ event: [String: Any], gemini: Bool) throws -> String {
        if event["error"] is [String: Any] { throw AgentStreamError.providerStopped("stream error") }
        var token = ""
        if gemini {
            if let feedback = event["promptFeedback"] as? [String: Any],
               let reason = feedback["blockReason"] as? String, reason != "BLOCK_REASON_UNSPECIFIED" {
                throw AgentStreamError.providerStopped(reason)
            }
            if let candidate = (event["candidates"] as? [[String: Any]])?.first {
                if let finish = candidate["finishReason"] as? String, finish != "FINISH_REASON_UNSPECIFIED" {
                    guard ["STOP", "MAX_TOKENS"].contains(finish) else { throw AgentStreamError.providerStopped(finish) }
                    finishReason = finish
                }
                let content = candidate["content"] as? [String: Any]
                for part in content?["parts"] as? [[String: Any]] ?? [] {
                    if part["thought"] as? Bool != true { token += part["text"] as? String ?? "" }
                    // Signed parts are opaque. Only coalesce plain text chunks.
                    if part.count == 1, let chunk = part["text"] as? String, parts.last?.count == 1,
                       let last = parts.last?["text"] as? String {
                        parts[parts.count - 1]["text"] = last + chunk
                    } else {
                        parts.append(part)
                    }
                }
            }
        } else if let choice = (event["choices"] as? [[String: Any]])?.first {
            if let finish = choice["finish_reason"] as? String {
                guard ["stop", "tool_calls", "length"].contains(finish) else { throw AgentStreamError.providerStopped(finish) }
                finishReason = finish
            }
            let delta = choice["delta"] as? [String: Any] ?? [:]
            token = (delta["content"] as? String ?? "") + (delta["refusal"] as? String ?? "")
            for piece in delta["tool_calls"] as? [[String: Any]] ?? [] {
                guard let index = piece["index"] as? Int, (0..<100).contains(index),
                      piece["type"] == nil || piece["type"] is NSNull || piece["type"] as? String == "function"
                else { throw AgentStreamError.invalidResponse }
                var call = openAICalls[index] ?? ["type": "function"]
                if let id = piece["id"] as? String, !id.isEmpty {
                    guard call["id"] == nil || call["id"] as? String == id else { throw AgentStreamError.invalidResponse }
                    call["id"] = id
                }
                var function = call["function"] as? [String: String] ?? [:]
                if let addition = piece["function"] as? [String: Any] {
                    for key in ["name", "arguments"] {
                        if let chunk = addition[key] as? String { function[key, default: ""] += chunk }
                    }
                }
                call["function"] = function
                openAICalls[index] = call
            }
        }
        text += token
        return token
    }

    func message(gemini: Bool) throws -> [String: Any] {
        guard finished else { throw AgentStreamError.interruptedStream }
        if gemini {
            let hasCalls = parts.contains { $0["functionCall"] != nil }
            guard !hasCalls || finishReason == "STOP" else {
                throw AgentStreamError.providerStopped(finishReason ?? "missing finish reason for tool calls")
            }
            return ["role": "model", "parts": parts.isEmpty ? [["text": "No visible response."]] : parts]
        }
        let calls = openAICalls.keys.sorted().compactMap { openAICalls[$0] }
        if finishReason == "tool_calls" && calls.isEmpty { throw AgentStreamError.invalidResponse }
        if !calls.isEmpty && (reachedTokenLimit || finishReason == nil) {
            throw AgentStreamError.providerStopped(finishReason ?? "missing finish reason for tool calls")
        }
        if calls.isEmpty { return ["role": "assistant", "content": text] }
        return ["role": "assistant", "content": text.isEmpty ? NSNull() as Any : text, "tool_calls": calls]
    }

    static func calls(in message: [String: Any], gemini: Bool) throws -> [AgentToolInvocation] {
        let raw = gemini
            ? (message["parts"] as? [[String: Any]] ?? []).compactMap { $0["functionCall"] }
            : message["tool_calls"] as? [Any] ?? []
        var ids = Set<String>()
        guard raw.count <= 16 else { throw AgentStreamError.invalidResponse }
        return try raw.map { item in
            guard let call = item as? [String: Any] else { throw AgentStreamError.invalidResponse }
            let id = call["id"] as? String
            if let id, (id.isEmpty || !ids.insert(id).inserted) { throw AgentStreamError.invalidResponse }
            if gemini {
                guard let name = call["name"] as? String, !name.isEmpty,
                      let args = (call["args"] ?? [:]) as? [String: Any] else { throw AgentStreamError.invalidResponse }
                let bytes = try AgentTurnPolicy.encode(args)
                guard bytes.count <= 65_536 else { throw AgentStreamError.invalidResponse }
                return AgentToolInvocation(id: id, name: name, arguments: String(decoding: bytes, as: UTF8.self))
            }
            guard let id, let function = call["function"] as? [String: String],
                  let name = function["name"], !name.isEmpty, let arguments = function["arguments"],
                  arguments.utf8.count <= 65_536 else {
                throw AgentStreamError.invalidResponse
            }
            return AgentToolInvocation(id: id, name: name, arguments: arguments)
        }
    }
}

final class PrivateHTTPSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
