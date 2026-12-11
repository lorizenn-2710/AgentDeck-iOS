import Foundation
import Combine

@MainActor
final class AppContainer: ObservableObject {
    static let shared = AppContainer()

    let workspace: WorkspaceStore
    let audit: AuditLogger
    let diagnostics: DiagnosticsStore
    let skills: SkillPackService
    let authSession: AuthSessionService
    let browser: BrowserController
    let selfTester: SelfTestRunner
    let brightness: BrightnessController
    let pythonRuntime: PythonRuntimeService
    let jsRuntime: JavaScriptPluginRuntime
    let gitService: LocalGitService
    let camera: BlackoutCameraService
    let webServer: WebDevServerService
    let audio: AudioRecorderService
    let biometrics: BiometricLockService
    let shell: TermuxShellEngine
    let linux: LinuxEnvironmentManager
    let connectivity: ConnectivityMonitor
    let approval = AgentApproval()
    @Published var terminalTask: Task<Void, Never>?
    @Published var agentTask: Task<Void, Never>?
    private(set) var toolRegistry: ToolRegistry!
    private(set) var agentRuntime: AgentRuntime!

    @Published var providers: [ProviderConfig]
    @Published var agents: [AgentProfile]
    @Published var plugins: [JSToolPlugin]
    @Published var sessions: [ChatSession]
    @Published var selectedAgentID: String
    @Published var selectedSessionID: UUID
    @Published var selectedTab: Int = 0
    @Published var agentDraft = ""
    @Published var agentDraftImages: [ImageAttachment] = []
    @Published var showCamera = false
    @Published var showCommandPalette = false
    @Published var pendingVaultOpenPath: String?

    private init() {
        let ws = WorkspaceStore()
        let logger = AuditLogger(workspace: ws)
        let diag = DiagnosticsStore(workspace: ws)
        let skillService = SkillPackService(workspace: ws)
        let auth = AuthSessionService()
        let browserCtrl = BrowserController()
        let bright = BrightnessController()
        let py = PythonRuntimeService(workspace: ws)
        let js = JavaScriptPluginRuntime(workspace: ws)
        let git = LocalGitService(workspace: ws)
        let media = MediaSessionOwnership()
        let cam = BlackoutCameraService(workspace: ws, audit: logger, brightness: bright, media: media)
        let web = WebDevServerService(workspace: ws, audit: logger)
        let aud = AudioRecorderService(workspace: ws, audit: logger, media: media)
        let bio = BiometricLockService()
        let sh = TermuxShellEngine()
        let net = ConnectivityMonitor()
        let linuxEnvironments = LinuxEnvironmentManager(workspaceURL: ws.filesRootURL,
                                                        homeURL: ws.rootURL.appendingPathComponent("home", isDirectory: true))
        let tester = SelfTestRunner(
            workspace: ws, pythonRuntime: py, jsRuntime: js, diagnostics: diag, skills: skillService,
            shell: sh, linux: linuxEnvironments
        )

        self.workspace = ws
        self.audit = logger
        self.diagnostics = diag
        self.skills = skillService
        self.authSession = auth
        self.browser = browserCtrl
        self.selfTester = tester
        self.brightness = bright
        self.pythonRuntime = py
        self.jsRuntime = js
        self.gitService = git
        self.camera = cam
        self.webServer = web
        self.audio = aud
        self.biometrics = bio
        self.shell = sh
        self.linux = linuxEnvironments
        self.connectivity = net
        net.start()

        logger.onEntry = { [weak diag] entry in
            guard entry.isError else { return }
            let subsystem: DiagnosticSubsystem
            switch entry.category {
            case .agent: subsystem = .agent
            case .workspace: subsystem = .shell
            case .camera: subsystem = .camera
            case .tool, .plugin: subsystem = .python
            case .system: subsystem = .app
            }
            diag?.record(.error, subsystem, entry.summary, detail: entry.detail)
        }
        browserCtrl.onConsoleError = { [weak diag] msg in
            diag?.record(.error, .web, "WebKit JS Error", detail: msg)
        }

        var loadedProviders = ws.loadJSON([ProviderConfig].self, fileName: "providers.json") ?? ProviderConfig.builtInDefaults
        for def in ProviderConfig.builtInDefaults {
            if let idx = loadedProviders.firstIndex(where: { $0.id == def.id }) {
                if loadedProviders[idx].oauth == nil { loadedProviders[idx].oauth = def.oauth }
                if loadedProviders[idx].remoteCommandName == nil { loadedProviders[idx].remoteCommandName = def.remoteCommandName }
            } else {
                loadedProviders.append(def)
            }
        }

        var loadedAgents = ws.loadJSON([AgentProfile].self, fileName: "agents.json") ?? AgentProfile.builtInDefaults
        for def in AgentProfile.builtInDefaults where !loadedAgents.contains(where: { $0.id == def.id }) {
            loadedAgents.insert(def, at: 0)
        }

        for index in loadedAgents.indices where loadedAgents[index].isBuiltIn {
            if ["codex", "agy", "agent-operator"].contains(loadedAgents[index].id) {
                let current = Set(loadedAgents[index].enabledTools)
                let missing = AgentProfile.fullDeveloperTools.filter { !current.contains($0) }
                if !missing.isEmpty { loadedAgents[index].enabledTools += missing }
            }
            if let def = AgentProfile.builtInDefaults.first(where: { $0.id == loadedAgents[index].id }) {
                if loadedAgents[index].displayStyle == nil { loadedAgents[index].displayStyle = def.displayStyle }
                if loadedAgents[index].enabledSkillIDs == nil { loadedAgents[index].enabledSkillIDs = def.enabledSkillIDs }
            }
        }

        let loadedPlugins = ws.loadJSON([JSToolPlugin].self, fileName: "plugins.json") ?? JSToolPlugin.samplePlugins
        let loadedSessions = ws.loadJSON([ChatSession].self, fileName: "sessions.json") ?? []

        self.providers = loadedProviders
        self.agents = loadedAgents
        self.plugins = loadedPlugins

        let defaultAgentID = loadedAgents.first(where: { $0.id == "codex" })?.id
            ?? loadedAgents.first?.id
            ?? "codex"
        self.selectedAgentID = defaultAgentID

        if let firstSession = loadedSessions.first {
            self.sessions = loadedSessions
            self.selectedSessionID = firstSession.id
            self.selectedAgentID = firstSession.agentID
        } else {
            let initial = ChatSession(title: "Codex / AGY Session", agentID: defaultAgentID)
            self.sessions = [initial]
            self.selectedSessionID = initial.id
        }

        self.toolRegistry = ToolRegistry(
            workspace: ws,
            pythonRuntime: py,
            jsRuntime: js,
            camera: cam,
            webServer: web,
            audio: aud,
            audit: logger,
            approval: approval,
            diagnostics: diag,
            skills: skillService,
            browser: browserCtrl,
            selfTester: tester,
            pluginsProvider: { [weak self] in self?.plugins ?? [] },
            pluginUpserter: { [weak self] plugin in self?.upsertPlugin(plugin) },
            pluginDeleter: { [weak self] id in self?.deletePlugin(id: id) },
            agentUpserter: { [weak self] profile in self?.upsertAgent(profile) },
            tabSelector: { [weak self] tab in self?.selectedTab = tab },
            shellExecutor: { [weak self] cmd in
                guard let self = self else { return ("Unavailable", false) }
                return await self.shell.runAgentCommand(cmd)
            }
        )
        approval.canAuthorize = { [weak bio] in bio?.isLocked == false }
        self.agentRuntime = AgentRuntime(
            toolRegistry: self.toolRegistry,
            audit: logger,
            workspace: ws,
            diagnostics: diag,
            skills: skillService,
            authSession: auth
        )
        self.shell.attach(container: self)
        seedStarterWorkspaceIfEmpty()

        logger.log(.system, "AgentDeck v3 booted", detail: "python=\(py.isCompiledIn) agents=\(loadedAgents.count) plugins=\(loadedPlugins.count)")
    }

    private func seedStarterWorkspaceIfEmpty() {
        let userFiles = workspace.listAllFilesRecursive().filter {
            !$0.isDirectory && !$0.relativePath.hasPrefix(".agentdeck")
        }
        guard userFiles.isEmpty else { return }
        let samplePy = """
        import os, platform, sys

        print("Xin chào từ AgentDeck iOS!")
        print("Python:", sys.version.split()[0], "| Kiến trúc:", platform.machine())
        print("Thư mục hiện tại:", os.getcwd())
        """
        let guideMD = """
        # Bắt đầu nhanh với AgentDeck iOS

        - Gõ `python3 hello.py` hoặc `edit hello.py` trong tab **Terminal**.
        - Cài công cụ CLI thuần Python ngay trên iPhone: `apt install cowsay` rồi chạy `cowsay Xin chao`.
        - Xem & chỉnh sửa tệp (Code / Hex / Plist / SQLite) trong tab **Tệp tin**.
        - Vào tab **Trợ lý AI** → cấu hình API Key / OAuth / Remote Bridge để dùng Codex & AGY.
        """
        try? workspace.writeFile("hello.py", content: samplePy)
        try? workspace.writeFile("notes/bat-dau.md", content: guideMD)
        _ = try? webServer.scaffoldStarterWebProject(in: "web-demo")
    }

    var activeAgent: AgentProfile {
        agents.first(where: { $0.id == selectedAgentID }) ?? agents.first ?? AgentProfile.builtInDefaults[0]
    }

    func agent(withID id: String) -> AgentProfile? {
        agents.first(where: { $0.id == id })
    }

    func provider(for agent: AgentProfile) -> ProviderConfig {
        providers.first(where: { $0.id == agent.providerID }) ?? providers.first ?? ProviderConfig.builtInDefaults[0]
    }

    func updateProvider(_ provider: ProviderConfig) {
        if let idx = providers.firstIndex(where: { $0.id == provider.id }) {
            providers[idx] = provider
        } else {
            providers.append(provider)
        }
        workspace.saveJSON(providers, fileName: "providers.json")
        audit.log(.system, "Updated provider", detail: provider.name)
    }

    func upsertAgent(_ profile: AgentProfile) {
        if let idx = agents.firstIndex(where: { $0.id == profile.id }) {
            agents[idx] = profile
        } else {
            agents.append(profile)
        }
        workspace.saveJSON(agents, fileName: "agents.json")
        audit.log(.agent, "Installed/updated agent", detail: profile.name)
    }

    func deleteAgent(id: String) {
        agents.removeAll { $0.id == id && !$0.isBuiltIn }
        if !agents.contains(where: { $0.id == selectedAgentID }), let first = agents.first {
            selectedAgentID = first.id
        }
        workspace.saveJSON(agents, fileName: "agents.json")
        audit.log(.agent, "Removed agent", detail: id)
    }

    func upsertPlugin(_ plugin: JSToolPlugin) {
        if let idx = plugins.firstIndex(where: { $0.id == plugin.id || $0.name == plugin.name }) {
            plugins[idx] = plugin
        } else {
            plugins.append(plugin)
        }
        workspace.saveJSON(plugins, fileName: "plugins.json")
        audit.log(.plugin, "Installed/updated JS plugin", detail: plugin.name)
    }

    func togglePlugin(id: String) {
        guard let idx = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[idx].isEnabled.toggle()
        workspace.saveJSON(plugins, fileName: "plugins.json")
    }

    func deletePlugin(id: String) {
        plugins.removeAll { $0.id == id }
        workspace.saveJSON(plugins, fileName: "plugins.json")
        audit.log(.plugin, "Removed JS plugin", detail: id)
    }

    func createSession(for agentID: String? = nil) -> ChatSession {
        let targetAgent = agentID ?? selectedAgentID
        let session = ChatSession(title: "Session \(sessions.count + 1)", agentID: targetAgent)
        sessions.insert(session, at: 0)
        selectedSessionID = session.id
        saveSessions()
        return session
    }

    func selectSession(_ session: ChatSession) {
        selectedSessionID = session.id
        selectedAgentID = session.agentID
    }

    func activateAgent(_ id: String) {
        guard agent(withID: id) != nil else { return }
        selectedAgentID = id
        if sessions.first(where: { $0.id == selectedSessionID })?.agentID != id {
            _ = createSession(for: id)
        }
    }

    func addToAgentDraft(_ text: String, image: ImageAttachment? = nil) {
        if !agentDraft.isEmpty { agentDraft += "\n\n" }
        agentDraft += text
        if let image { agentDraftImages.append(image) }
        selectedTab = 1
    }

    func stopTasks() {
        terminalTask?.cancel()
        agentTask?.cancel()
        approval.resolve(false)
    }

    func checkpointFile(for id: UUID) -> String { "turn-\(id.uuidString).json" }

    func appendMessage(_ msg: ChatMessage, to sessionID: UUID) {
        guard let idx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard !sessions[idx].messages.contains(where: { $0.id == msg.id }) else { return }
        sessions[idx].messages.append(msg)
        sessions[idx].updatedAt = Date()
        if sessions[idx].title.hasPrefix("Session") || sessions[idx].title.contains("Codex / AGY"),
           msg.role == .user {
            sessions[idx].title = msg.content.isEmpty ? "Image attachment" : String(msg.content.prefix(34))
        }
        saveSessions()
    }

    func discardPendingMessage(_ userID: UUID, in sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        guard !hasCompletedTurn(user: userID, session: sessionID) else { return }
        sessions[index].messages.removeAll { $0.id == userID || ($0.transient == true && $0.toolCallID == userID.uuidString) }
        saveSessions()
    }

    func hasCompletedTurn(user: UUID, session: UUID) -> Bool {
        sessions.first(where: { $0.id == session })?.messages.contains {
            $0.role == .assistant && $0.toolCallID == user.uuidString && $0.transient != true
        } == true
    }

    func finishTurn(_ result: AgentTurnResult, user: UUID, session: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == session }) else { return }
        if !hasCompletedTurn(user: user, session: session) {
            sessions[index].messages.removeAll { $0.toolCallID == user.uuidString && $0.transient == true }
            var message = result.assistantMessage
            message.toolCallID = user.uuidString
            sessions[index].messages.append(message)
            sessions[index].updatedAt = Date()
        }
        if workspace.saveJSON(sessions, fileName: "sessions.json"), hasCompletedTurn(user: user, session: session) {
            workspace.removeCheckpoint(named: checkpointFile(for: session))
        }
    }

    func runSnippet(_ source: String, language: String, path: String? = nil) {
        guard terminalTask == nil, !shell.isBusy else { return }
        selectedTab = 0
        terminalTask = Task {
            defer { terminalTask = nil }
            if ["py", "python", "python3"].contains(language) {
                let directory = path.flatMap { try? workspace.resolveWorkspacePath($0).deletingLastPathComponent() } ?? workspace.filesRootURL
                let result = await pythonRuntime.runCode(source, workingDir: directory, argv: [path ?? "<snippet>"])
                shell.appendLine(result.combinedOutput, isError: result.exitCode != 0)
            } else if ["js", "javascript"].contains(language) {
                let result = await jsRuntime.evaluateScript(source)
                shell.appendLine(result.error ?? result.output, isError: result.error != nil)
            } else {
                await shell.runCommandLine(source, ignoreREPL: true)
            }
        }
    }

    func clearSession(_ sessionID: UUID) {
        guard let idx = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        workspace.removeCheckpoint(named: checkpointFile(for: sessionID))
        sessions[idx].messages.removeAll()
        sessions[idx].updatedAt = Date()
        saveSessions()
    }

    func saveSessions() {
        workspace.saveJSON(sessions, fileName: "sessions.json")
    }
}
