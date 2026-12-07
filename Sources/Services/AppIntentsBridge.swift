import Foundation
import AppIntents

struct StartBlackoutRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Blackout Recording"
    static var description = IntentDescription("Opens AgentDeck and starts OLED Blackout Camera recording.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NotificationCenter.default.post(name: .agentDeckTriggerBlackoutRecord, object: nil)
        return .result(dialog: "Starting Blackout Cam recording in AgentDeck.")
    }
}

struct RunTerminalCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "Run AgentDeck Shell Command"
    static var description = IntentDescription("Runs a sandbox shell command inside AgentDeck.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Command")
    var command: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard !AppContainer.shared.biometrics.isLocked else { return .result(value: "Unlock AgentDeck first.") }
        let output = await AppContainer.shared.shell.runCommandLine(command, echoToTerminal: true)
        return .result(value: output.isEmpty ? "Done" : output)
    }
}

struct AskAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask AgentDeck AI Agent"
    static var description = IntentDescription("Sends a prompt to the active installed AI agent in AgentDeck.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Prompt")
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let container = AppContainer.shared
        guard !container.biometrics.isLocked else { return .result(value: "Unlock AgentDeck first.") }
        let agent = container.activeAgent
        let provider = container.provider(for: agent)
        let result = await container.agentRuntime.runTurn(
            agent: agent,
            provider: provider,
            history: [],
            userPrompt: prompt,
            onStatus: { _ in }
        )
        return .result(value: result.assistantMessage.content)
    }
}

struct AgentDeckShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartBlackoutRecordingIntent(),
            phrases: [
                "Start blackout recording in \(.applicationName)",
                "Blackout camera in \(.applicationName)"
            ],
            shortTitle: "Blackout Record",
            systemImageName: "video.fill"
        )
        AppShortcut(
            intent: AskAgentIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Run agent in \(.applicationName)"
            ],
            shortTitle: "Ask AI Agent",
            systemImageName: "cpu.fill"
        )
    }
}

extension Notification.Name {
    static let agentDeckTriggerBlackoutRecord = Notification.Name("com.astrix.agentdeck.triggerBlackoutRecord")
}
