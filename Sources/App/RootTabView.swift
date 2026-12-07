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
                Tab("Terminal", systemImage: "terminal.fill", value: 0) {
                    TerminalView()
                }
                Tab("Trợ lý AI", systemImage: "sparkles", value: 1) {
                    AgentConsoleView()
                }
                Tab("Công cụ", systemImage: "square.grid.2x2.fill", value: 2) {
                    WorkbenchView()
                }
                Tab("Tệp tin", systemImage: "folder.fill", value: 3) {
                    WorkspaceVaultView()
                }
                Tab("Hệ thống", systemImage: "gearshape.fill", value: 4) {
                    SystemSettingsView()
                }
            }
            .tint(appearance.accent)
            .disabled(biometrics.isLocked || camera.isBlackoutActive)
            .accessibilityHidden(biometrics.isLocked || camera.isBlackoutActive)
            .environment(\.defaultMinListRowHeight, appearance.compact ? 40 : 49)
            .background {
                HStack {
                    ForEach(0..<5) { index in
                        Button("Chọn tab \(index + 1)") {
                            if !biometrics.isLocked && !camera.isBlackoutActive { container.selectedTab = index }
                        }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    }
                    Button("Mở bảng lệnh nhanh") {
                        if !biometrics.isLocked && !camera.isBlackoutActive { container.showCommandPalette = true }
                    }
                    .keyboardShortcut("p", modifiers: .command)
                    Button("Dừng tác vụ") { container.stopTasks() }.keyboardShortcut(".", modifiers: .command)
                    Button("Ngắt tác vụ") { container.stopTasks() }.keyboardShortcut("c", modifiers: .control)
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
                .foregroundStyle(.primary)
            if let err = biometrics.lastError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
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
        .background(Color(.systemBackground).ignoresSafeArea())
        .task { await biometrics.authenticate() }
    }
}
