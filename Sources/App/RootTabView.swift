import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var camera: BlackoutCameraService
    @EnvironmentObject private var biometrics: BiometricLockService
    @ObservedObject var approval: AgentApproval
    private let appearance = DeckAppearance()

    init(approval: AgentApproval) { self.approval = approval }

    var body: some View {
        ZStack {
            TabView(selection: $container.selectedTab) {
                TerminalView()
                    .tabItem { Label("Terminal", systemImage: "terminal.fill") }.tag(0)
                AgentConsoleView()
                    .tabItem { Label("Trợ lý AI", systemImage: "sparkles") }.tag(1)
                WorkbenchView()
                    .tabItem { Label("Công cụ", systemImage: "square.grid.2x2.fill") }.tag(2)
                WorkspaceVaultView()
                    .tabItem { Label("Tệp tin", systemImage: "folder.fill") }.tag(3)
                SystemSettingsView()
                    .tabItem { Label("Hệ thống", systemImage: "gearshape.fill") }.tag(4)
            }
            .tint(appearance.accent)
            .disabled(biometrics.isLocked || camera.isBlackoutActive)
            .accessibilityHidden(biometrics.isLocked || camera.isBlackoutActive)
            .environment(\.defaultMinListRowHeight, appearance.compact ? 40 : 49)
            .toolbarBackground(appearance.panel, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .background {
                HStack {
                    ForEach(0..<5) { index in
                        Button("Select tab \(index + 1)") { if !biometrics.isLocked && !camera.isBlackoutActive { container.selectedTab = index } }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    }
                    Button("Open command palette") { if !biometrics.isLocked && !camera.isBlackoutActive { container.showCommandPalette = true } }
                        .keyboardShortcut("p", modifiers: .command)
                    Button("Stop current task") { container.stopTasks() }.keyboardShortcut(".", modifiers: .command)
                    Button("Interrupt current task") { container.stopTasks() }.keyboardShortcut("c", modifiers: .control)
                }
                .opacity(0.01)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }

            if camera.isBlackoutActive {
                BlackoutCurtainOverlay().transition(.opacity).zIndex(999)
            }

            if biometrics.isLocked && !camera.isBlackoutActive {
                biometricLockOverlay.transition(.opacity).zIndex(1000)
            }
        }
        .statusBarHidden(camera.isBlackoutActive)
        .persistentSystemOverlays(camera.isBlackoutActive ? .hidden : .automatic)
        .onChange(of: biometrics.isLocked) { _, locked in
            if locked { container.showCommandPalette = false; container.stopTasks() }
        }
        .sheet(isPresented: $container.showCommandPalette) {
            CommandPaletteView()
        }
        .sheet(item: Binding(get: { approval.request }, set: { if $0 == nil { approval.resolve(false) } })) { request in
            NavigationStack {
                ScrollView {
                    DiffText(text: request.detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .navigationTitle(request.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Từ chối") { approval.resolve(false) } }
                    ToolbarItem(placement: .confirmationAction) { Button("Cho phép lần này") { approval.resolve(true) } }
                }
            }
        }
    }

    private var biometricLockOverlay: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(appearance.accent)
            Text("Khóa bảo mật AgentDeck")
                .font(.title3.weight(.semibold))
                .foregroundStyle(appearance.text)
            if let err = biometrics.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(appearance.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            Button {
                Task { await biometrics.authenticate() }
            } label: {
                Label("Mở khóa bằng Face ID / Mật mã", systemImage: "faceid")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(appearance.accent, in: Capsule())
            }
            .disabled(biometrics.isAuthenticating)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.background.ignoresSafeArea())
        .task { await biometrics.authenticate() }
    }
}
