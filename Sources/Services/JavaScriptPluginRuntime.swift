import Foundation
@preconcurrency import Dispatch
import JavaScriptCore

struct JSExecutionResult {
    let output: String
    let logs: [String]
    let error: String?
}

// Each JSContext stays on its worker. The semaphore serializes evaluations.
final class JavaScriptPluginRuntime: @unchecked Sendable {
    private let workspace: WorkspaceStore
    private let available = DispatchSemaphore(value: 1)

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
    }

    func executePlugin(_ plugin: JSToolPlugin, argumentsJSON: String, environment: [String: String] = [:]) async -> JSExecutionResult {
        await run(plugin.script, entry: "run(__args, __ctx)", arguments: argumentsJSON, environment: environment)
    }

    func evaluateScript(
        _ code: String, argumentsJSON: String = "{}", environment: [String: String] = [:]
    ) async -> JSExecutionResult {
        await run("(function(args, ctx) {\n" + code + "\n})(__args, __ctx);",
            entry: nil, arguments: argumentsJSON, environment: environment)
    }

    private func run(_ script: String, entry: String?, arguments: String, environment: [String: String]) async -> JSExecutionResult {
        let operation = JSOperation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard operation.attach(continuation) else { return }
                guard available.wait(timeout: .now()) == .success else {
                    operation.finish(JSExecutionResult(output: "", logs: [], error: "A JavaScript evaluation is still active."))
                    return
                }
                let timeout = DispatchWorkItem {
                    operation.finish(JSExecutionResult(output: "", logs: [], error: "JavaScript exceeded the time limit."))
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
                DispatchQueue.global(qos: .userInitiated).async {
                    defer { timeout.cancel(); self.available.signal() }
                    guard operation.isActive else { return }
                    let result = self.runSynchronously(script: script, entryCall: entry, argumentsJSON: arguments,
                        environment: environment, operation: operation)
                    operation.finish(result)
                }
            }
        } onCancel: {
            operation.finish(JSExecutionResult(output: "", logs: [], error: "Interrupted."))
        }
    }

    private final class JSOperation: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<JSExecutionResult, Never>?
        private var result: JSExecutionResult?

        var isActive: Bool { lock.withLock { result == nil } }

        func attach(_ new: CheckedContinuation<JSExecutionResult, Never>) -> Bool {
            let prior = lock.withLock {
                if result == nil { continuation = new }
                return result
            }
            if let prior { new.resume(returning: prior); return false }
            return true
        }

        func finish(_ value: JSExecutionResult) {
            let waiter = lock.withLock {
                guard result == nil else { return nil as CheckedContinuation<JSExecutionResult, Never>? }
                result = value
                let current = continuation
                continuation = nil
                return current
            }
            waiter?.resume(returning: value)
        }
    }

    private func runSynchronously(
        script: String,
        entryCall: String?,
        argumentsJSON: String,
        environment: [String: String],
        operation: JSOperation
    ) -> JSExecutionResult {
        guard let context = JSContext() else {
            return JSExecutionResult(output: "", logs: [], error: "Failed to initialize JSContext.")
        }

        var capturedLogs: [String] = []
        var capturedError: String?

        context.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JavaScript error"
        }

        let logBlock: @convention(block) (String) -> Void = { msg in
            if operation.isActive && capturedLogs.count < 512 { capturedLogs.append(String(msg.prefix(4096))) }
        }
        let nowISOBlock: @convention(block) () -> String = {
            ISO8601DateFormatter().string(from: Date())
        }
        let kvGetBlock: @convention(block) (String) -> String = { key in
            operation.isActive ? self.workspace.kvGet(key) ?? "" : ""
        }
        let kvSetBlock: @convention(block) (String, String) -> Bool = { key, value in
            guard operation.isActive else { return false }
            self.workspace.kvSet(key, value: value)
            return true
        }
        let readFileBlock: @convention(block) (String) -> String = { path in
            operation.isActive ? (try? self.workspace.readFile(path)) ?? "" : ""
        }
        let writeFileBlock: @convention(block) (String, String) -> Bool = { path, content in
            guard operation.isActive else { return false }
            do {
                try self.workspace.writeFile(path, content: content)
                return true
            } catch {
                capturedLogs.append("writeFile error: \(error.localizedDescription)")
                return false
            }
        }
        let listFilesBlock: @convention(block) (String) -> String = { dir in
            guard operation.isActive else { return "[]" }
            let items = (try? self.workspace.listFiles(in: dir)) ?? []
            let names = items.map { $0.isDirectory ? "\($0.relativePath)/" : $0.relativePath }
            if let data = try? JSONSerialization.data(withJSONObject: names),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return "[]"
        }
        let envGetBlock: @convention(block) (String) -> String = { key in
            environment[key] ?? ""
        }
        let httpGetBlock: @convention(block) (String) -> String = { urlString in
            guard operation.isActive, let url = URL(string: urlString), url.scheme == "https", url.host != nil else {
                return "ERROR: Invalid URL"
            }
            let sem = DispatchSemaphore(value: 0)
            let response = JSHTTPResponse()
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.httpMethod = "GET"
            let session = URLSession(configuration: .ephemeral, delegate: PrivateHTTPSessionDelegate(), delegateQueue: nil)
            let task = session.dataTask(with: request) { data, _, error in
                if let error {
                    response.store("ERROR: \(error.localizedDescription)")
                } else if let data {
                    response.store(String(decoding: data.prefix(262_144), as: UTF8.self))
                }
                sem.signal()
            }
            task.resume()
            defer { session.invalidateAndCancel() }
            let limit = Date().addingTimeInterval(16)
            while operation.isActive && Date() < limit {
                if sem.wait(timeout: .now() + 0.15) == .success { return response.load() }
            }
            return "ERROR: HTTP request stopped."
        }

        let ctxObject = JSValue(newObjectIn: context)
        ctxObject?.setObject(logBlock, forKeyedSubscript: "log" as NSString)
        ctxObject?.setObject(nowISOBlock, forKeyedSubscript: "nowISO" as NSString)
        ctxObject?.setObject(kvGetBlock, forKeyedSubscript: "kvGet" as NSString)
        ctxObject?.setObject(kvSetBlock, forKeyedSubscript: "kvSet" as NSString)
        ctxObject?.setObject(readFileBlock, forKeyedSubscript: "readFile" as NSString)
        ctxObject?.setObject(writeFileBlock, forKeyedSubscript: "writeFile" as NSString)
        ctxObject?.setObject(listFilesBlock, forKeyedSubscript: "listFiles" as NSString)
        ctxObject?.setObject(envGetBlock, forKeyedSubscript: "env" as NSString)
        ctxObject?.setObject(httpGetBlock, forKeyedSubscript: "httpGet" as NSString)

        let consoleObj = JSValue(newObjectIn: context)
        consoleObj?.setObject(logBlock, forKeyedSubscript: "log" as NSString)
        context.setObject(consoleObj, forKeyedSubscript: "console" as NSString)
        context.setObject(ctxObject, forKeyedSubscript: "__ctx" as NSString)
        context.setObject(ctxObject, forKeyedSubscript: "ctx" as NSString)

        let safeJSON = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : argumentsJSON
        context.setObject(safeJSON, forKeyedSubscript: "__rawArgs" as NSString)
        context.evaluateScript("var __args = {}; try { __args = JSON.parse(__rawArgs); } catch (e) { __args = { raw: __rawArgs }; }")

        let firstEval = context.evaluateScript(script)
        if let err = capturedError {
            return JSExecutionResult(output: "", logs: capturedLogs, error: err)
        }

        let finalValue: JSValue?
        if let entryCall = entryCall {
            finalValue = context.evaluateScript(entryCall)
        } else {
            finalValue = firstEval
        }

        if let err = capturedError {
            return JSExecutionResult(output: "", logs: capturedLogs, error: err)
        }

        let outString: String
        if let val = finalValue, !val.isUndefined, !val.isNull {
            outString = val.toString() ?? ""
        } else {
            outString = capturedLogs.joined(separator: "\n")
        }

        return JSExecutionResult(output: outString, logs: capturedLogs, error: nil)
    }
}

private final class JSHTTPResponse: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func store(_ value: String) { lock.withLock { self.value = value } }
    func load() -> String { lock.withLock { value } }
}
