import Foundation
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

struct AgentTurnResult {
    let assistantMessage: ChatMessage
    var toolRecords: [ToolCallRecord] { assistantMessage.toolCalls }
    var complete: Bool { assistantMessage.transient != true }
}

@MainActor
final class AgentRuntime {
    private let toolRegistry: ToolRegistry
    private let audit: AuditLogger
    private let workspace: WorkspaceStore
    private let diagnostics: DiagnosticsStore?
    private let skills: SkillPackService?
    private let authSession: AuthSessionService?
    private let transport: URLSession
    private var activeCheckpoints = Set<String>()

    init(
        toolRegistry: ToolRegistry,
        audit: AuditLogger,
        workspace: WorkspaceStore,
        diagnostics: DiagnosticsStore? = nil,
        skills: SkillPackService? = nil,
        authSession: AuthSessionService? = nil
    ) {
        self.toolRegistry = toolRegistry
        self.audit = audit
        self.workspace = workspace
        self.diagnostics = diagnostics
        self.skills = skills
        self.authSession = authSession
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 300
        transport = URLSession(configuration: configuration, delegate: PrivateHTTPSessionDelegate(), delegateQueue: nil)
    }

    func runTurn(
        agent: AgentProfile, provider: ProviderConfig, history: [ChatMessage], userPrompt: String,
        modelOverride: String? = nil, maxStepsOverride: Int? = nil,
        attachments: [ImageAttachment] = [], checkpointID: String? = nil,
        userID: UUID = UUID(), resume: Bool = false,
        onStream: @escaping (String) -> Void = { _ in },
        onStatus: @escaping (String) -> Void
    ) async -> AgentTurnResult {
        let key = checkpointID ?? UUID().uuidString
        let checkpointFile = "turn-\(key).json"
        guard key.range(of: "^[A-Za-z0-9-]{1,80}$", options: .regularExpression) != nil,
              activeCheckpoints.insert(key).inserted else { return failure("This session already has an active turn.") }
        defer { activeCheckpoints.remove(key) }
        var user = ChatMessage(id: userID, role: .user, content: userPrompt)
        user.attachments = attachments

        let operation = Task { @MainActor in
            let modelOverride = (modelOverride ?? agent.modelOverride).trimmingCharacters(in: .whitespacesAndNewlines)
            let saved = resume ? workspace.loadJSON(AgentCheckpoint.self, fileName: checkpointFile) : nil
            let storedModel = saved?.model
            let model = storedModel ?? (modelOverride.isEmpty ? provider.defaultModel : modelOverride)
            let maxLimit = UserDefaults.standard.string(forKey: "approvalPolicy") == ApprovalPolicy.fullAutonomous.rawValue ? 64 : 32
            let connection = "\(provider.id)|\(provider.kind.rawValue)|\(provider.baseURL)|\(model)"
            let checkpoint: AgentCheckpoint
            if resume {
                guard let saved, saved.connection == connection, saved.user.id == userID else { return failure("The saved turn requires its original provider and model.") }
                checkpoint = saved
            } else {
                checkpoint = AgentCheckpoint(user: user, connection: connection,
                    model: model, maxSteps: min(maxLimit, max(1, maxStepsOverride ?? agent.maxSteps)))
            }
            if provider.resolvedAuthMode == .remoteBridge {
                return await runRemoteBridgeTurn(agent: agent, provider: provider, checkpoint: checkpoint, onStream: onStream, onStatus: onStatus)
            }
            if provider.kind == .appleFoundation {
                return await runOnDevice(agent: agent, history: history, checkpoint: checkpoint,
                                         file: checkpointFile, onStatus: onStatus)
            }
            return await runWebTurn(
                agent: agent, provider: provider, model: model, history: history,
                checkpoint: checkpoint, file: checkpointFile,
                maxSteps: min(maxLimit, max(1, checkpoint.maxSteps ?? maxStepsOverride ?? agent.maxSteps)),
                onStream: onStream, onStatus: onStatus
            )
        }
        let lease = BackgroundLease { operation.cancel() }
        let result = await withTaskCancellationHandler {
            await operation.value
        } onCancel: {
            operation.cancel()
        }
        lease.end()
        if checkpointID == nil { workspace.removeCheckpoint(named: checkpointFile) }
        return result
    }

    private func runWebTurn(
        agent: AgentProfile, provider: ProviderConfig, model: String, history: [ChatMessage],
        checkpoint initial: AgentCheckpoint, file: String, maxSteps: Int,
        onStream: @escaping (String) -> Void, onStatus: (String) -> Void
    ) async -> AgentTurnResult {
        var state = initial
        let gemini = provider.kind == .geminiNative
        let allowed = Set(agent.enabledTools)
        do {
            try AgentTurnPolicy.validate(state, gemini: gemini, maxSteps: maxSteps)
            if let answer = state.answer { return completed(answer, state: state) }
            try workspace.saveCheckpoint(state, named: file)
            let isOAuth = provider.resolvedAuthMode == .oauthPKCE
            let apiKey: String
            if isOAuth, let bearer = await authSession?.validBearerToken(for: provider), !bearer.isEmpty {
                apiKey = bearer
            } else {
                apiKey = KeychainStore.shared.load(provider.apiKeyKeychainID)
            }
            var request = try makeRequest(provider: provider, model: model, key: apiKey, useBearerForGemini: isOAuth)
            let current = try userFrame(state.user, gemini: gemini)
            let definitions = gemini
                ? toolRegistry.geminiFunctionDeclarations(allowedNames: allowed)
                : toolRegistry.openAIToolsPayload(allowedNames: allowed)
            let budget = provider.id == "ollama_lan" ? 8_000 : 24_000
            let skillBlock = skills?.composedPrompt(for: agent) ?? ""
            let instruction = agent.systemPrompt + skillBlock + "\n" + AgentTurnPolicy.strategyInstruction
            var older: [[[String: Any]]] = []
            var historyBudget = budget
            for pair in AgentTurnPolicy.historyTurns(history, before: state.user).reversed() {
                var earlier = pair[0]
                if earlier.attachments?.isEmpty == false {
                    earlier.content += "\n[Earlier image attachment omitted from context]"
                    earlier.attachments = nil
                }
                let reply = pair[1]
                let plain: [[String: Any]] = [assistantFrame(reply.content, gemini: gemini)]
                var frames = plain
                if let trace = reply.providerTrace, trace.connection == state.connection,
                   let decoded = try? trace.frames.map(AgentTurnPolicy.decode), !decoded.isEmpty,
                   (try? AgentTurnPolicy.groups(decoded, gemini: gemini)) != nil {
                    let compacted = AgentTurnPolicy.compact(decoded, gemini: gemini, outputBytes: 900)
                    if AgentTurnPolicy.estimatedTokens(compacted) <= 3_000 { frames = compacted }
                }
                let group = [try userFrame(earlier, gemini: gemini)] + frames
                historyBudget -= AgentTurnPolicy.estimatedTokens(group)
                if historyBudget < 0 { break }
                older.append(group)
            }
            older.reverse()

            while state.step < maxSteps {
                try Task.checkCancellation()
                if state.pending == nil {
                    onStatus("Step \(state.step + 1) of \(maxSteps)")
                    let active = try AgentTurnPolicy.groups(state.frames.map(AgentTurnPolicy.decode), gemini: gemini)
                    let compacted = active.enumerated().map { index, group in
                        AgentTurnPolicy.compact(group, gemini: gemini, outputBytes: index == active.count - 1 ? 4_000 : 900)
                    }
                    let steer = state.records.contains { $0.retrySuppressed == true || $0.outcomeUnknown == true }
                    let system = instruction + (steer ? "\nA repeated or interrupted action has been blocked. Use a different strategy or ask the user." : "")
                    let remaining = budget - AgentTurnPolicy.estimatedTokens(definitions) - AgentTurnPolicy.estimatedTokens(system)
                    let frames: [[String: Any]]
                    do {
                        frames = try AgentTurnPolicy.select(older: older, active: compacted, user: current, budget: remaining)
                    } catch AgentStreamError.contextLimit {
                        let abbreviated = active.map { AgentTurnPolicy.compact($0, gemini: gemini, outputBytes: 600) }
                        frames = try AgentTurnPolicy.select(older: older, active: abbreviated, user: current, budget: remaining)
                    }
                    var body: [String: Any] = gemini
                        ? ["systemInstruction": ["parts": [["text": system]]], "contents": frames]
                        : ["model": model, "messages": [["role": "system", "content": system]] + frames, "stream": true]
                    if !definitions.isEmpty { body["tools"] = gemini ? [["functionDeclarations": definitions]] : definitions }
                    let payload = try JSONSerialization.data(withJSONObject: body)
                    guard payload.count <= 18_000_000 else { throw AgentStreamError.contextLimit }
                    request.httpBody = payload
                    let turn = try await stream(request, provider: provider, gemini: gemini, onStream: onStream)
                    let frame = try turn.message(gemini: gemini)
                    let calls = try AgentStreamingTurn.calls(in: frame, gemini: gemini)
                    if calls.isEmpty {
                        state.frames.append(try AgentTurnPolicy.encode(frame))
                        state.answer = turn.text.isEmpty ? "The model returned no visible text." : turn.text
                        if turn.reachedTokenLimit { state.answer? += "\n\nThe provider reached its output token limit." }
                        try workspace.saveCheckpoint(state, named: file)
                        return completed(state.answer ?? "", state: state)
                    }
                    state.pending = try AgentTurnPolicy.encode(frame)
                    try workspace.saveCheckpoint(state, named: file)
                }

                guard let pending = state.pending else { throw AgentStreamError.invalidResponse }
                let calls = try AgentStreamingTurn.calls(in: AgentTurnPolicy.decode(pending), gemini: gemini)
                let previouslySuppressed = state.records.dropLast(state.nextTool).contains { $0.retrySuppressed == true }
                while state.nextTool < calls.count {
                    try Task.checkCancellation()
                    let call = calls[state.nextTool]
                    var record: ToolCallRecord
                    if state.executingTool {
                        record = ToolCallRecord(id: UUID().uuidString, name: call.name, argumentsJSON: call.arguments,
                            output: "Execution outcome is unknown after interruption. Verify state before attempting this operation again.",
                            succeeded: false, durationMs: 0, outcomeUnknown: true)
                    } else if let reason = AgentTurnPolicy.stopReason(for: call, records: state.records) {
                        record = ToolCallRecord(id: UUID().uuidString, name: call.name, argumentsJSON: call.arguments,
                            output: reason, succeeded: false, durationMs: 0, retrySuppressed: true)
                    } else {
                        state.executingTool = true
                        try workspace.saveCheckpoint(state, named: file)
                        onStatus("Running \(call.name)")
                        record = await toolRegistry.execute(name: call.name, argumentsJSON: call.arguments, allowedNames: allowed)
                    }
                    if !record.succeeded, record.retrySuppressed != true, record.outcomeUnknown != true,
                       AgentTurnPolicy.stopReason(for: call, records: state.records + [record]) != nil {
                        record.output += "\n" + AgentTurnPolicy.strategyInstruction
                    }
                    state.records.append(record)
                    state.responses.append(try AgentTurnPolicy.encode(AgentTurnPolicy.response(for: call, record: record, gemini: gemini)))
                    state.nextTool += 1
                    state.executingTool = false
                    try workspace.saveCheckpoint(state, named: file)
                }
                state.frames.append(pending)
                if gemini {
                    state.frames.append(try AgentTurnPolicy.encode(["role": "user", "parts": try state.responses.map(AgentTurnPolicy.decode)]))
                } else {
                    state.frames += state.responses
                }
                state.pending = nil
                state.responses = []
                state.nextTool = 0
                state.step += 1
                // A model that ignored the recovery instruction gets one attempt to change course.
                if previouslySuppressed && state.records.suffix(calls.count).contains(where: { $0.retrySuppressed == true }) {
                    state.answer = "The agent kept requesting a blocked operation. Check the last tool error or give it a different approach."
                    state.frames.append(try AgentTurnPolicy.encode(assistantFrame(state.answer ?? "", gemini: gemini)))
                    try workspace.saveCheckpoint(state, named: file)
                    return completed(state.answer ?? "", state: state)
                }
                try workspace.saveCheckpoint(state, named: file)
            }
            state.answer = "Tool step limit reached."
            state.frames.append(try AgentTurnPolicy.encode(assistantFrame(state.answer ?? "", gemini: gemini)))
            try workspace.saveCheckpoint(state, named: file)
            return completed(state.answer ?? "", state: state)
        } catch {
            let message = Task.isCancelled ? "Stopped. Resume to continue from the last checkpoint." : error.localizedDescription
            audit.log(.agent, message, isError: !Task.isCancelled)
            return failure(message, records: state.records)
        }
    }

    private func runRemoteBridgeTurn(
        agent: AgentProfile,
        provider: ProviderConfig,
        checkpoint: AgentCheckpoint,
        onStream: (String) -> Void,
        onStatus: (String) -> Void
    ) async -> AgentTurnResult {
        let cmd = (provider.remoteCommandName ?? agent.id).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            diagnostics?.record(.error, .auth, "Missing Remote CLI command for \(provider.name)")
            return failure("Configure Remote CLI command name in System settings.")
        }
        onStatus("Running '\(cmd)' on Remote PC Bridge…")
        let (output, succeeded) = await RemoteHostBridge.run(arguments: [cmd, checkpoint.user.content])
        if !succeeded {
            diagnostics?.record(.error, .auth, "Remote PC Bridge '\(cmd)' failed", detail: output)
            return failure("Remote PC CLI '\(cmd)' error:\n\(output)")
        }
        onStream(output)
        var state = checkpoint
        state.answer = output.isEmpty ? "(Remote CLI completed with empty output)" : output
        return completed(state.answer ?? "", state: state)
    }

    private func makeRequest(provider: ProviderConfig, model: String, key: String, useBearerForGemini: Bool = false) throws -> URLRequest {
        guard var endpoint = URLComponents(string: provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              endpoint.host != nil, endpoint.user == nil, endpoint.password == nil,
              endpoint.query == nil, endpoint.fragment == nil,
              endpoint.scheme?.lowercased() == "https" || (provider.id == "ollama_lan" && endpoint.scheme == "http" && key.isEmpty)
        else { throw URLError(.badURL) }
        let gemini = provider.kind == .geminiNative
        if key.isEmpty && (gemini || endpoint.host == "api.openai.com") {
            let modeHint = provider.resolvedAuthMode == .oauthPKCE ? "Sign in via OAuth in System settings." : "Configure the API key or OAuth in System settings."
            throw NSError(domain: "AgentDeck.Provider", code: 1, userInfo: [NSLocalizedDescriptionKey: modeHint])
        }
        if gemini {
            guard model.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else { throw URLError(.badURL) }
            endpoint.path = endpoint.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            endpoint.path = "/\(endpoint.path)/models/\(model):streamGenerateContent".replacingOccurrences(of: "//", with: "/")
            endpoint.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        } else {
            let base = endpoint.path.hasSuffix("/") ? String(endpoint.path.dropLast()) : endpoint.path
            endpoint.path = base + "/chat/completions"
        }
        guard let url = endpoint.url else { throw URLError(.badURL) }
        // timeoutIntervalForRequest is URLSession's inactivity timer: it fires
        // when no bytes arrive for 60 s, which is the stream idle limit.
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        for (name, value) in provider.extraHeaders where endpoint.scheme == "https" {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !key.isEmpty {
            let useBearer = !gemini || useBearerForGemini
            request.setValue(useBearer ? "Bearer \(key)" : key, forHTTPHeaderField: useBearer ? "Authorization" : "x-goog-api-key")
        }
        return request
    }

    private func userFrame(_ message: ChatMessage, gemini: Bool) throws -> [String: Any] {
        var parts: [[String: Any]] = []
        if !message.content.isEmpty {
            parts.append(gemini ? ["text": message.content] : ["type": "text", "text": message.content])
        }
        let attachments = message.attachments ?? []
        guard attachments.count <= 4 else { throw AgentStreamError.contextLimit }
        for attachment in attachments {
            let url = workspace.imageURL(attachment)
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true, attachment.mimeType == "image/jpeg",
                  let size = info.fileSize, size <= 3_000_000 else {
                throw WorkspaceError.encodingFailed
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 3_000_001) ?? Data()
            guard !data.isEmpty, data.count <= 3_000_000 else { throw WorkspaceError.encodingFailed }
            let base64 = data.base64EncodedString()
            if gemini {
                parts.append(["inlineData": ["mimeType": attachment.mimeType, "data": base64]])
            } else {
                parts.append(["type": "image_url", "image_url": ["url": "data:\(attachment.mimeType);base64,\(base64)"]])
            }
        }
        if parts.isEmpty { parts.append(gemini ? ["text": " "] : ["type": "text", "text": " "]) }
        return gemini ? ["role": "user", "parts": parts] : ["role": "user", "content": parts]
    }

    private func assistantFrame(_ text: String, gemini: Bool) -> [String: Any] {
        gemini ? ["role": "model", "parts": [["text": text.isEmpty ? " " : text]]] : ["role": "assistant", "content": text]
    }

    private func stream(
        _ request: URLRequest, provider: ProviderConfig, gemini: Bool,
        onStream: (String) -> Void
    ) async throws -> AgentStreamingTurn {
        for attempt in 0...3 {
            try Task.checkCancellation()
            onStream("")
            var receivedPartial = false
            do {
                return try await readStream(request, gemini: gemini) { text in
                    if !text.isEmpty { receivedPartial = true }
                    onStream(text)
                }
            } catch {
                // Never replay a turn that already produced text for the user:
                // the transcript would jump backwards or duplicate content.
                if receivedPartial { throw error }
                // A revoked/rotated OAuth token may still look unexpired. Refresh
                // once and retry the same request with the new bearer.
                if let streamError = error as? AgentStreamError,
                   case .http(401, _) = streamError, attempt == 0,
                   let fresh = await authSession?.forceRefresh(for: provider), !fresh.isEmpty {
                    if provider.id == "openai" {
                        _ = KeychainStore.shared.save(fresh, for: provider.apiKeyKeychainID)
                    }
                    var retried = request
                    retried.setValue("Bearer \(fresh)", forHTTPHeaderField: "Authorization")
                    retried.setValue(nil, forHTTPHeaderField: "x-goog-api-key")
                    do {
                        return try await readStream(retried, gemini: gemini, onStream: onStream)
                    } catch {
                        throw error
                    }
                }
                let delay: TimeInterval?
                switch error {
                case AgentStreamError.http(let code, let retry)
                    where [429, 500, 502, 503, 504].contains(code):
                    delay = retry
                case let network as URLError
                    where [.timedOut, .networkConnectionLost, .notConnectedToInternet].contains(network.code):
                    delay = nil
                default: throw error
                }
                guard attempt < 3 else { throw error }
                let wait = max(0, min(60, delay ?? pow(2, Double(attempt)) + Double.random(in: 0...0.5)))
                try await Task.sleep(for: .seconds(wait))
            }
        }
        throw AgentStreamError.interruptedStream
    }

    private func readStream(_ request: URLRequest, gemini: Bool, onStream: (String) -> Void) async throws -> AgentStreamingTurn {
        let (bytes, response) = try await transport.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { throw AgentStreamError.invalidResponse }
        guard (200...299).contains(response.statusCode) else {
            let retry = AgentRetryPolicy.retryAfterSeconds(response.value(forHTTPHeaderField: "Retry-After"))
            throw AgentStreamError.http(response.statusCode, retry)
        }
        var turn = AgentStreamingTurn()
        var decoder = AgentSSEDecoder()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard let event = try decoder.feed(byte), !event.isEmpty else { continue }
            if event == "[DONE]" {
                turn.markDone()
                break
            }
            let token = try turn.ingest(AgentTurnPolicy.decode(Data(event.utf8)), gemini: gemini)
            if !token.isEmpty { onStream(turn.text) }
        }
        guard turn.finished else { throw AgentStreamError.interruptedStream }
        return turn
    }

    private func completed(_ text: String, state: AgentCheckpoint) -> AgentTurnResult {
        var message = ChatMessage(role: .assistant, content: text, toolCalls: state.records)
        message.providerTrace = ProviderTrace(connection: state.connection, frames: state.frames)
        return AgentTurnResult(assistantMessage: message)
    }

    private func failure(_ text: String, records: [ToolCallRecord] = []) -> AgentTurnResult {
        var message = ChatMessage(role: .assistant, content: text, toolCalls: records)
        message.transient = true
        return AgentTurnResult(assistantMessage: message)
    }

    private func runOnDevice(agent: AgentProfile, history: [ChatMessage], checkpoint initial: AgentCheckpoint,
                             file: String, onStatus: (String) -> Void) async -> AgentTurnResult {
        var state = initial
        guard (state.user.attachments ?? []).isEmpty else { return failure("Select a vision-capable OpenAI or Gemini model to attach images.") }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), case .available = SystemLanguageModel.default.availability {
            let allowed = Set(agent.enabledTools)
            let list = toolRegistry.allToolDefinitions(allowedNames: allowed).map(\.name).joined(separator: ", ")
            let instructions = agent.systemPrompt + "\n" + AgentTurnPolicy.strategyInstruction
                + "\nFor a tool reply with JSON {\"tool\":\"name\",\"args\":{}}. Tools: " + list
            let maxSteps = min(4, max(1, state.maxSteps ?? agent.maxSteps))
            do {
                guard (0...maxSteps).contains(state.step), state.records.count == state.step,
                      state.responses.isEmpty, state.nextTool == 0, state.frames.isEmpty,
                      !state.executingTool || state.pending != nil else { throw AgentStreamError.invalidCheckpoint }
                if let answer = state.answer { return completed(answer, state: state) }
                try workspace.saveCheckpoint(state, named: file)
                while state.step < maxSteps {
                    try Task.checkCancellation()
                    if state.pending == nil {
                        onStatus("On-device step \(state.step + 1)")
                        let question = "User: " + state.user.content
                        let budget = 3_000 - AgentTurnPolicy.estimatedTokens(instructions) - AgentTurnPolicy.estimatedTokens(question)
                        guard budget > 0 else { throw AgentStreamError.contextLimit }
                        let records = state.records.suffix(4).map {
                            "Tool \($0.name) returned: " + AgentTurnPolicy.clip($0.output, bytes: 600)
                        }.joined(separator: "\n")
                        var remaining = budget - AgentTurnPolicy.estimatedTokens(records)
                        guard remaining > 0 else { throw AgentStreamError.contextLimit }
                        var earlier: [String] = []
                        for pair in AgentTurnPolicy.historyTurns(history, before: state.user).reversed() {
                            let text = pair.map { "\($0.role.rawValue): \($0.content)" }.joined(separator: "\n")
                            remaining -= AgentTurnPolicy.estimatedTokens(text)
                            if remaining < 0 { break }
                            earlier.append(text)
                        }
                        let prompt = (earlier.reversed() + [question, records]).joined(separator: "\n")
                        let session = LanguageModelSession(instructions: instructions)
                        let answer = try await session.respond(to: prompt).content
                        let json = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                        let object = json.hasPrefix("```json") && json.hasSuffix("```")
                            ? String(json.dropFirst(7).dropLast(3)) : json
                        guard let call = try? AgentTurnPolicy.decode(Data(object.utf8)),
                              call["tool"] is String else {
                            state.answer = answer
                            try workspace.saveCheckpoint(state, named: file)
                            return completed(answer, state: state)
                        }
                        state.pending = try AgentTurnPolicy.encode(call)
                        try workspace.saveCheckpoint(state, named: file)
                    }
                    guard let data = state.pending else { throw AgentStreamError.invalidCheckpoint }
                    let call = try AgentTurnPolicy.decode(data)
                    guard let name = call["tool"] as? String, let args = (call["args"] ?? [:]) as? [String: Any] else {
                        throw AgentStreamError.invalidResponse
                    }
                    let arguments = String(decoding: try AgentTurnPolicy.encode(args), as: UTF8.self)
                    let invocation = AgentToolInvocation(id: nil, name: name, arguments: arguments)
                    let record: ToolCallRecord
                    if state.executingTool {
                        record = ToolCallRecord(id: UUID().uuidString, name: name, argumentsJSON: arguments,
                            output: "Execution outcome is unknown after interruption. Verify the result.",
                            succeeded: false, durationMs: 0, outcomeUnknown: true)
                    } else if let reason = AgentTurnPolicy.stopReason(for: invocation, records: state.records) {
                        record = ToolCallRecord(id: UUID().uuidString, name: name, argumentsJSON: arguments, output: reason,
                            succeeded: false, durationMs: 0, retrySuppressed: true)
                    } else {
                        state.executingTool = true
                        try workspace.saveCheckpoint(state, named: file)
                        record = await toolRegistry.execute(name: name, argumentsJSON: arguments, allowedNames: allowed)
                    }
                    state.records.append(record)
                    state.pending = nil
                    state.executingTool = false
                    state.step += 1
                    if state.records.filter({ $0.retrySuppressed == true }).count >= 2 {
                        state.answer = "The agent kept requesting a blocked operation. Check the last tool error or give it a different approach."
                    }
                    try workspace.saveCheckpoint(state, named: file)
                    if let answer = state.answer { return completed(answer, state: state) }
                }
                state.answer = "Tool step limit reached."
                try workspace.saveCheckpoint(state, named: file)
                return completed(state.answer ?? "", state: state)
            } catch {
                return failure(Task.isCancelled ? "Stopped. Resume to continue from the last checkpoint." : error.localizedDescription, records: state.records)
            }
        }
        #endif
        return failure("Apple Intelligence is unavailable on this device.")
    }

}

@MainActor
private final class BackgroundLease {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(cancel: @escaping () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "AgentDeck turn") { [weak self] in
            cancel()
            Task { @MainActor in self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        let previous = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(previous)
    }
}
