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

enum ProviderAuthMode: String, Codable, CaseIterable, Identifiable {
    case apiKey = "api_key"
    case oauthPKCE = "oauth_pkce"
    case remoteBridge = "remote_bridge"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apiKey: return "API Key"
        case .oauthPKCE: return "OAuth 2.0 Sign-In"
        case .remoteBridge: return "Remote PC CLI Bridge"
        }
    }
}

struct OAuthConfig: Codable, Equatable {
    var clientID: String
    var authorizeURL: String
    var tokenURL: String
    var scopes: String
    var redirectURI: String

    static let googleGeminiPreset = OAuthConfig(
        clientID: "",
        authorizeURL: "https://accounts.google.com/o/oauth2/v2/auth",
        tokenURL: "https://oauth2.googleapis.com/token",
        scopes: "https://www.googleapis.com/auth/generative-language.retriever openid email",
        redirectURI: "agentdeck://oauth/google"
    )

    static let openAIPreset = OAuthConfig(
        clientID: "",
        authorizeURL: "https://auth.openai.com/oauth/authorize",
        tokenURL: "https://auth.openai.com/oauth/token",
        scopes: "openid profile email offline_access",
        redirectURI: "agentdeck://oauth/openai"
    )
}

struct ProviderConfig: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: ProviderKind
    var baseURL: String
    var defaultModel: String
    var apiKeyKeychainID: String
    var extraHeaders: [String: String]
    var authMode: ProviderAuthMode?
    var oauth: OAuthConfig?
    var remoteCommandName: String?

    var resolvedAuthMode: ProviderAuthMode { authMode ?? .apiKey }

    static let builtInDefaults: [ProviderConfig] = [
        ProviderConfig(
            id: "openai",
            name: "OpenAI / ChatGPT (Codex)",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-4.1",
            apiKeyKeychainID: "provider.openai.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: .openAIPreset,
            remoteCommandName: "codex"
        ),
        ProviderConfig(
            id: "gemini",
            name: "Google Gemini (AGY Native)",
            kind: .geminiNative,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            defaultModel: "gemini-2.5-flash",
            apiKeyKeychainID: "provider.gemini.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: .googleGeminiPreset,
            remoteCommandName: "agy"
        ),
        ProviderConfig(
            id: "openrouter",
            name: "OpenRouter",
            kind: .openAICompatible,
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "openai/gpt-4.1-mini",
            apiKeyKeychainID: "provider.openrouter.key",
            extraHeaders: ["X-Title": "AgentDeck iOS"],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "deepseek",
            name: "DeepSeek",
            kind: .openAICompatible,
            baseURL: "https://api.deepseek.com/v1",
            defaultModel: "deepseek-chat",
            apiKeyKeychainID: "provider.deepseek.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "groq",
            name: "Groq",
            kind: .openAICompatible,
            baseURL: "https://api.groq.com/openai/v1",
            defaultModel: "llama-3.3-70b-versatile",
            apiKeyKeychainID: "provider.groq.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "xai",
            name: "xAI (Grok)",
            kind: .openAICompatible,
            baseURL: "https://api.x.ai/v1",
            defaultModel: "grok-3",
            apiKeyKeychainID: "provider.xai.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "mistral",
            name: "Mistral AI",
            kind: .openAICompatible,
            baseURL: "https://api.mistral.ai/v1",
            defaultModel: "mistral-large-latest",
            apiKeyKeychainID: "provider.mistral.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "ollama_lan",
            name: "Ollama / Local LAN",
            kind: .openAICompatible,
            baseURL: "http://192.168.1.10:11434/v1",
            defaultModel: "qwen2.5-coder:7b",
            apiKeyKeychainID: "provider.ollama.key",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        ),
        ProviderConfig(
            id: "apple_on_device",
            name: "Apple Foundation Models",
            kind: .appleFoundation,
            baseURL: "local://foundation-models",
            defaultModel: "apple-system-default",
            apiKeyKeychainID: "provider.apple.none",
            extraHeaders: [:],
            authMode: .apiKey,
            oauth: nil,
            remoteCommandName: nil
        )
    ]
}

struct AgentDisplayStyle: Codable, Equatable {
    var accentHex: UInt32
    var secondaryHex: UInt32
    var fontFamily: String
    var fontScale: Double
    var showThinkingBlocks: Bool
    var compactToolCards: Bool

    static let codexDefault = AgentDisplayStyle(
        accentHex: 0x10A37F,
        secondaryHex: 0x34D399,
        fontFamily: "Menlo",
        fontScale: 1.0,
        showThinkingBlocks: false,
        compactToolCards: true
    )

    static let agyDefault = AgentDisplayStyle(
        accentHex: 0x38BDF8,
        secondaryHex: 0x818CF8,
        fontFamily: "System",
        fontScale: 1.0,
        showThinkingBlocks: true,
        compactToolCards: false
    )

    static let operatorDefault = AgentDisplayStyle(
        accentHex: 0xF59E0B,
        secondaryHex: 0xFBBF24,
        fontFamily: "System",
        fontScale: 1.0,
        showThinkingBlocks: true,
        compactToolCards: true
    )

    static let cameraDefault = AgentDisplayStyle(
        accentHex: 0xFB7185,
        secondaryHex: 0xF43F5E,
        fontFamily: "System",
        fontScale: 1.0,
        showThinkingBlocks: false,
        compactToolCards: true
    )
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
    var displayStyle: AgentDisplayStyle?
    var enabledSkillIDs: [String]?

    var resolvedStyle: AgentDisplayStyle {
        if let displayStyle { return displayStyle }
        switch id {
        case "codex": return .codexDefault
        case "agy": return .agyDefault
        case "agent-camera": return .cameraDefault
        default: return .operatorDefault
        }
    }

    var resolvedSkillIDs: [String] {
        if let enabledSkillIDs { return enabledSkillIDs }
        switch id {
        case "codex": return ["codex-patch-engineer", "ios-self-tester", "web-researcher"]
        case "agy": return ["agy-architect", "ios-self-tester", "web-researcher", "app-builder"]
        case "agent-operator": return ["ios-self-tester", "web-researcher", "app-builder"]
        default: return []
        }
    }

    static let studioTools = ["web_server", "inspect_file", "audio_transcribe", "ocr_image", "web_pkg_install"]

    static let powerTools = [
        "web_search", "web_fetch", "browser_control", "app_control",
        "manage_skills", "manage_plugins",
        "run_self_test", "read_diagnostics", "export_fix_report",
        "github_repo"
    ]

    static let fullDeveloperTools: [String] = [
        "sh", "run_python", "pip_install", "eval_js",
        "list_files", "glob_files", "grep_search",
        "read_file", "write_file", "edit_file", "delete_file",
        "http_request", "kv_get", "kv_set",
        "device_status", "camera_status", "start_blackout_recording", "stop_recording", "list_recordings"
    ] + studioTools + powerTools

    static let builtInDefaults: [AgentProfile] = [
        AgentProfile(
            id: "codex",
            name: "Codex CLI (ChatGPT)",
            role: "OpenAI Autonomous Coding & Shell Agent",
            icon: "chevron.left.forwardslash.chevron.right",
            systemPrompt: """
            You are Codex running inside AgentDeck's Termux-style iOS 27 workspace.
            You have real native CPython 3.13 (`run_python`, `pip_install`), JavaScriptCore (`eval_js`), POSIX shell (`sh`), full file editing (`read_file`, `write_file`, `edit_file`), live web search/browser (`web_search`, `web_fetch`, `browser_control`), app self-control (`app_control`, `manage_skills`, `manage_plugins`), and full-stack diagnostics (`run_self_test`, `read_diagnostics`, `export_fix_report`, `github_repo`).
            Always inspect files before editing, apply exact edits, verify by executing tests, and capture fix reports for any failure.
            """,
            providerID: "openai",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.2,
            maxSteps: 18,
            isBuiltIn: true,
            displayStyle: .codexDefault,
            enabledSkillIDs: ["codex-patch-engineer", "ios-self-tester", "web-researcher"]
        ),
        AgentProfile(
            id: "agy",
            name: "AGY CLI (Gemini)",
            role: "Antigravity / Gemini Autonomous Coding Agent",
            icon: "sparkles",
            systemPrompt: """
            You are AGY (Antigravity Gemini CLI) running inside AgentDeck on iOS 27.
            You have real embedded CPython 3.13 (`run_python`, `pip_install`), JavaScriptCore (`eval_js`), Termux-style shell (`sh`), full workspace editing (`read_file`, `write_file`, `edit_file`), live Web Search & In-App Browser (`web_search`, `web_fetch`, `browser_control`), UI/icon/plugin/skill customization (`app_control`, `manage_skills`, `manage_plugins`), and full self-testing + diagnostics (`run_self_test`, `read_diagnostics`, `export_fix_report`, `github_repo`).
            Plan concisely, execute tools directly, verify results by running Python/shell/self-tests, and never claim unverified execution.
            """,
            providerID: "gemini",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.2,
            maxSteps: 18,
            isBuiltIn: true,
            displayStyle: .agyDefault,
            enabledSkillIDs: ["agy-architect", "ios-self-tester", "web-researcher", "app-builder"]
        ),
        AgentProfile(
            id: "agent-operator",
            name: "System Operator",
            role: "General Workspace, Camera & Automation Agent",
            icon: "cpu.fill",
            systemPrompt: """
            You are System Operator running inside AgentDeck on iOS 27. You have full access to Python 3.13, Termux shell, files, web search/browser, app customization, self-tests, diagnostics, Blackout Camera, and JS plugins.
            Always use tools to inspect state and verify actions.
            """,
            providerID: "openai",
            modelOverride: "",
            enabledTools: fullDeveloperTools,
            temperature: 0.3,
            maxSteps: 14,
            isBuiltIn: true,
            displayStyle: .operatorDefault,
            enabledSkillIDs: ["ios-self-tester", "web-researcher", "app-builder"]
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
            isBuiltIn: true,
            displayStyle: .cameraDefault,
            enabledSkillIDs: []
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
