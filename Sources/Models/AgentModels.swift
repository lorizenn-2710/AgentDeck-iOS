import Foundation

enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case openAICompatible = "openai_compatible"
    case geminiNative = "gemini_native"
    case appleFoundation = "apple_foundation"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI / ChatGPT Compatible"
        case .geminiNative: return "Google Gemini Native REST"
        case .appleFoundation: return "Apple On-Device (iOS 26/27)"
        }
    }
}

struct ProviderConfig: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: ProviderKind
    var baseURL: String
    var defaultModel: String
    var apiKeyKeychainID: String
    var extraHeaders: [String: String]

    static let builtInDefaults: [ProviderConfig] = [
        ProviderConfig(
            id: "openai",
            name: "OpenAI / ChatGPT (Codex)",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4.1",
            apiKeyKeychainID: "provider.openai.key",
            extraHeaders: [:]
        ),
        ProviderConfig(
            id: "gemini",
            name: "Google Gemini (AGY Native)",
            kind: .geminiNative,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            defaultModel: "gemini-2.5-flash",
            apiKeyKeychainID: "provider.gemini.key",
            extraHeaders: [:]
        ),
        ProviderConfig(
            id: "openrouter",
            name: "OpenRouter",
            kind: .openAICompatible,
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "openai/gpt-4.1-mini",
            apiKeyKeychainID: "provider.openrouter.key",
            extraHeaders: ["X-Title": "AgentDeck iOS"]
        ),
        ProviderConfig(
            id: "ollama_lan",
            name: "Ollama / Local LAN",
            kind: .openAICompatible,
            baseURL: "http://192.168.1.10:11434/v1",
            defaultModel: "qwen2.5-coder:7b",
            apiKeyKeychainID: "provider.ollama.key",
            extraHeaders: [:]
        ),
        ProviderConfig(
            id: "apple_on_device",
            name: "Apple Foundation Models",
            kind: .appleFoundation,
            baseURL: "local://foundation-models",
            defaultModel: "apple-system-default",
            apiKeyKeychainID: "provider.apple.none",
            extraHeaders: [:]
        )
    ]
}

struct AgentProfile: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var role: String
    var icon: String
    var systemPrompt: String
    var providerID: String
    var modelOverride: String
    var enabledTools: [String]
    var temperature: Double
    var maxSteps: Int
    var isBuiltIn: Bool

    static let studioTools = ["web_server", "inspect_file", "audio_transcribe", "ocr_image", "web_pkg_install"]

    static let fullDeveloperTools: [String] = [
        "sh", "run_python", "pip_install", "eval_js",
        "list_files", "glob_files", "grep_search",
        "read_file", "write_file", "edit_file", "delete_file",
        "http_request", "kv_get", "kv_set",
        "device_status", "camera_status", "start_blackout_recording", "stop_recording", "list_recordings"
    ] + studioTools

    static let builtInDefaults: [AgentProfile] = [
        AgentProfile(
            id: "codex",
            name: "Codex CLI (ChatGPT)",
            role: "OpenAI Autonomous Coding & Shell Agent",
            icon: "chevron.left.forwardslash.chevron.right",
            systemPrompt: """
            You are Codex running inside AgentDeck's Termux-style iOS 27 workspace.
            You have real native CPython 3.13 (`run_python`, `pip_install`), JavaScriptCore (`eval_js`), POSIX shell with pipes/git (`sh`), and full file editing tools (`read_file`, `write_file`, `edit_file`, `glob_files`, `grep_search`).
            Always inspect files before editing, apply minimal exact edits via `edit_file`, verify code by executing it with `run_python` or `sh`, and report concrete outputs.
            """,
            providerID: "openai",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.2,
            maxSteps: 14,
            isBuiltIn: true
        ),
        AgentProfile(
            id: "agy",
            name: "AGY CLI (Gemini)",
            role: "Antigravity / Gemini Autonomous Coding Agent",
            icon: "sparkles",
            systemPrompt: """
            You are AGY (Antigravity Gemini CLI) running inside AgentDeck on iOS 27.
            You have real embedded CPython 3.13 (`run_python`, `pip_install`), JavaScriptCore (`eval_js`), Termux-style shell (`sh` with pipes, git, curl, python3, pip), and complete workspace editing tools (`read_file`, `write_file`, `edit_file`, `glob_files`, `grep_search`).
            Plan concisely, execute tools directly, verify results by running Python/shell checks, and never claim unverified execution.
            """,
            providerID: "gemini",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.2,
            maxSteps: 14,
            isBuiltIn: true
        ),
        AgentProfile(
            id: "agent-operator",
            name: "System Operator",
            role: "General Workspace, Camera & Automation Agent",
            icon: "cpu.fill",
            systemPrompt: """
            You are System Operator running inside AgentDeck on iOS 27. You have access to Python 3.13, Termux shell, files, HTTP, Blackout Camera control, and user-installed plugins.
            Always use tools to inspect state and verify actions.
            """,
            providerID: "openai",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.3,
            maxSteps: 10,
            isBuiltIn: true
        ),
        AgentProfile(
            id: "agent-camera",
            name: "Blackout Cam Controller",
            role: "Stealth Recording & Vault Assistant",
            icon: "video.fill",
            systemPrompt: """
            You manage the Blackout Cam module inside AgentDeck on iOS 27.
            Check camera status, start OLED blackout recording, stop recording, and list/organize saved recordings.
            """,
            providerID: "apple_on_device",
            modelOverride: "",
            enabledTools: [
                "camera_status", "start_blackout_recording", "stop_recording",
                "list_recordings", "device_status", "kv_get", "kv_set"
            ],
            temperature: 0.2,
            maxSteps: 5,
            isBuiltIn: true
        )
    ]
}

struct ToolParameterSpec: Codable, Identifiable, Equatable {
    var id: String { name }
    var name: String
    var type: String
    var description: String
    var required: Bool
}

struct JSToolPlugin: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var description: String
    var parameters: [ToolParameterSpec]
    var script: String
    var isEnabled: Bool
    var version: String

    static let samplePlugins: [JSToolPlugin] = [
        JSToolPlugin(
            id: "plugin-json-formatter",
            name: "js_format_note",
            description: "Creates a timestamped structured markdown note in notes/ using JavaScriptCore.",
            parameters: [
                ToolParameterSpec(name: "title", type: "string", description: "Note title", required: true),
                ToolParameterSpec(name: "body", type: "string", description: "Note content", required: true)
            ],
            script: """
            function run(args, ctx) {
              var slug = String(args.title || "note").toLowerCase().replace(/[^a-z0-9]+/g, "-");
              var path = "notes/" + slug + ".md";
              var content = "# " + args.title + "\\n\\n- Created: " + ctx.nowISO() + "\\n\\n" + args.body + "\\n";
              ctx.writeFile(path, content);
              return JSON.stringify({ saved: true, path: path, bytes: content.length });
            }
            """,
            isEnabled: true,
            version: "1.0.0"
        ),
        JSToolPlugin(
            id: "plugin-ip-check",
            name: "js_fetch_json_field",
            description: "Fetches a JSON URL via ctx.httpGet and extracts a top-level field.",
            parameters: [
                ToolParameterSpec(name: "url", type: "string", description: "Target HTTP/HTTPS URL returning JSON", required: true),
                ToolParameterSpec(name: "field", type: "string", description: "Optional top-level key to extract", required: false)
            ],
            script: """
            function run(args, ctx) {
              var raw = ctx.httpGet(args.url);
              var data = JSON.parse(raw);
              if (args.field && Object.prototype.hasOwnProperty.call(data, args.field)) {
                return JSON.stringify({ field: args.field, value: data[args.field] });
              }
              return JSON.stringify(data);
            }
            """,
            isEnabled: true,
            version: "1.0.0"
        )
    ]
}

enum ChatRole: String, Codable {
    case system
    case user
    case assistant
    case tool
}

struct ToolCallRecord: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var argumentsJSON: String
    var output: String
    var succeeded: Bool
    var durationMs: Int
    var diff: String? = nil
    var outcomeUnknown: Bool? = nil
    var retrySuppressed: Bool? = nil
}

struct ChatMessage: Codable, Identifiable, Equatable {
    var id: UUID
    var role: ChatRole
    var content: String
    var timestamp: Date
    var toolCalls: [ToolCallRecord]
    var toolCallID: String?
    var toolName: String?
    var attachments: [ImageAttachment]? = nil
    var providerTrace: ProviderTrace? = nil
    var transient: Bool? = nil

    init(
        id: UUID = UUID(),
        role: ChatRole,
        content: String,
        timestamp: Date = Date(),
        toolCalls: [ToolCallRecord] = [],
        toolCallID: String? = nil,
        toolName: String? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
    }
}

struct ChatSession: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var agentID: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [ChatMessage]

    init(
        id: UUID = UUID(),
        title: String = "New Session",
        agentID: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.agentID = agentID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

struct ImageAttachment: Codable, Identifiable, Equatable {
    let id: UUID
    let mimeType: String
    var filename: String { id.uuidString + ".jpg" }
}

struct ProviderTrace: Codable, Equatable {
    let connection: String
    let frames: [Data]
}

struct AgentCheckpoint: Codable {
    let user: ChatMessage
    let connection: String
    var model: String? = nil
    var maxSteps: Int? = nil
    var step = 0
    var frames: [Data] = []
    var records: [ToolCallRecord] = []
    var pending: Data?
    var nextTool = 0
    var executingTool = false
    var responses: [Data] = []
    var answer: String?
}
