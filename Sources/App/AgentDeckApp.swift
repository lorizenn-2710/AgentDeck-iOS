import SwiftUI

@main
struct AgentDeckApp: App {
    @StateObject private var container = AppContainer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView(approval: container.approval)
                .environmentObject(container)
                .environmentObject(container.shell)
                .environmentObject(container.camera)
                .environmentObject(container.webServer)
                .environmentObject(container.audio)
                .environmentObject(container.biometrics)
                .environmentObject(container.audit)
                .environmentObject(container.diagnostics)
                .environmentObject(container.skills)
                .environmentObject(container.authSession)
                .environmentObject(container.browser)
                .environmentObject(container.selfTester)
                .environmentObject(container.connectivity)
                .onReceive(NotificationCenter.default.publisher(for: .agentDeckTriggerBlackoutRecord)) { _ in
                    guard !container.biometrics.isLocked else { return }
                    container.selectedTab = 3
                    container.showCamera = true
                    Task {
                        await container.camera.startRecording(forceBlackout: true)
                    }
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                container.approval.resolve(false)
                container.webServer.stop()
                container.camera.handleAppResignActive()
                container.biometrics.lockIfEnabled()
            }
        }
    }
}
