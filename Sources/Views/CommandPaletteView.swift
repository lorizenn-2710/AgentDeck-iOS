import SwiftUI

struct CommandPaletteView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var webServer: WebDevServerService
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var files: [WorkspaceFileItem] = []
    @FocusState private var searchFocused: Bool
    private var appearance = DeckAppearance()

    private struct QuickAction: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let run: () -> Void
    }

    private var actions: [QuickAction] {
        [
            QuickAction(id: "tab-term", title: "Open Terminal", subtitle: "Termux shell, Python 3.13, Codex, AGY", icon: "terminal", tint: appearance.accent) {
                container.selectedTab = 0
            },
            QuickAction(id: "tab-agent", title: "Open AI Agent Console", subtitle: "Multimodal ChatGPT Codex & Gemini AGY", icon: "sparkles", tint: appearance.info) {
                container.selectedTab = 1
            },
            QuickAction(id: "tab-work", title: "Open Workbench Studio", subtitle: "Web Studio, Audio, OCR, Net/Crypto, Packages", icon: "square.grid.2x2.fill", tint: appearance.accent) {
                container.selectedTab = 2
            },
            QuickAction(id: "tab-files", title: "Open Filza File Lab", subtitle: "Code Editor, Hex, Plist, SQLite, QuickLook", icon: "folder.fill", tint: appearance.warning) {
                container.selectedTab = 3
            },
            QuickAction(id: "tab-sys", title: "Open System Settings", subtitle: "Providers, Keychain, Themes, Extra Keys, Face ID", icon: "gearshape.fill", tint: .secondary) {
                container.selectedTab = 4
            },
            QuickAction(id: "act-cam", title: "Launch Blackout Cam", subtitle: "OLED screen-off & proximity video recording", icon: "video.fill", tint: appearance.danger) {
                container.selectedTab = 3
                container.showCamera = true
            },
            QuickAction(id: "act-web", title: webServer.isRunning ? "Stop Local HTTP Server" : "Start Local HTTP Server (:8080)", subtitle: webServer.isRunning ? webServer.localURLString : "Serve /Workspace over loopback HTTP to Safari", icon: "globe", tint: appearance.info) {
                if webServer.isRunning { webServer.stop() }
                else { _ = webServer.start(relativeDir: "", port: 8080) }
            },
            QuickAction(id: "act-codex", title: "Switch Agent -> Codex (ChatGPT)", subtitle: "OpenAI autonomous coding CLI", icon: "chevron.left.forwardslash.chevron.right", tint: appearance.accent) {
                container.activateAgent("codex")
                container.selectedTab = 1
            },
            QuickAction(id: "act-agy", title: "Switch Agent -> AGY (Gemini)", subtitle: "Google Gemini native function-calling CLI", icon: "sparkles", tint: appearance.info) {
                container.activateAgent("agy")
                container.selectedTab = 1
            }
        ]
    }

    private var filteredActions: [QuickAction] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return actions }
        return actions.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredFiles: [WorkspaceFileItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return Array(files.prefix(8)) }
        return Array(files.filter { $0.relativePath.localizedCaseInsensitiveContains(q) }.prefix(12))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(appearance.accent)
                    TextField("Jump to studio, agent, command, or file...", text: $query)
                        .font(.body)
                        .focused($searchFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
                .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
                .padding(12)

                List {
                    if !filteredActions.isEmpty {
                        Section("Commands & Studios") {
                            ForEach(filteredActions) { item in
                                Button {
                                    item.run()
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: item.icon)
                                            .foregroundStyle(item.tint)
                                            .frame(width: 26)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(appearance.text)
                                            Text(item.subtitle)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .listRowBackground(appearance.panel)
                            }
                        }
                    }

                    if !filteredFiles.isEmpty {
                        Section("Workspace Files") {
                            ForEach(filteredFiles) { file in
                                Button {
                                    container.selectedTab = 3
                                    container.pendingVaultOpenPath = file.relativePath
                                    dismiss()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "doc.text")
                                            .foregroundStyle(appearance.accent)
                                        Text(file.relativePath)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(appearance.text)
                                        Spacer()
                                        Text("\(file.sizeBytes) B")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .listRowBackground(appearance.panel)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(appearance.background)
            .navigationTitle("Command Palette")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task {
                searchFocused = true
                let store = container.workspace
                let snapshot = await Task.detached(priority: .utility) {
                    store.listAllFilesRecursive().filter { !$0.isDirectory }
                }.value
                if !Task.isCancelled { files = snapshot }
            }
        }
    }
}
