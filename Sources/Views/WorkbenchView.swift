import SwiftUI

struct WorkbenchView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var webServer: WebDevServerService
    @EnvironmentObject private var audio: AudioRecorderService
    @EnvironmentObject private var camera: BlackoutCameraService
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    private let appearance = DeckAppearance()

    @Environment(\.dynamicTypeSize) private var typeSize
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 285 : 140), spacing: 12)]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Live Telemetry Strip
                    let statusLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                    statusLayout {
                        statusChip(
                            title: "Python 3.13",
                            value: "\(container.pythonRuntime.pipList().count) pip",
                            tint: appearance.warning
                        )
                        statusChip(
                            title: "Web Server",
                            value: webServer.isRunning ? ":\(webServer.port)" : "Off",
                            tint: webServer.isRunning ? appearance.accent : .secondary
                        )
                        statusChip(
                            title: "Audio",
                            value: audio.isRecording ? "REC" : "\(audio.clips.count) clips",
                            tint: audio.isRecording ? appearance.danger : appearance.info
                        )
                    }

                    // Primary Packages & AI CLIs Card
                    NavigationLink {
                        AgentsPluginsView()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "shippingbox.fill")
                                .font(.title2)
                                .foregroundStyle(.black)
                                .frame(width: 44, height: 44)
                                .background(appearance.accent, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Packages, PyPI & AI Agents")
                                    .font(.headline)
                                    .foregroundStyle(appearance.text)
                                Text("\(container.agents.count) AI CLIs · \(container.plugins.count) JS plugins · PyPI pip installer")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(appearance.border, lineWidth: 0.75))
                    }

                    Text("STUDIO MODULES")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: columns, spacing: 12) {
                        NavigationLink { WebStudioView() } label: {
                            bentoTile(
                                title: "Web Studio",
                                subtitle: "HTML/CSS/JS · DevTools · Safari HTTP",
                                icon: "globe",
                                tint: appearance.info,
                                badge: webServer.isRunning ? "LIVE" : nil
                            )
                        }

                        NavigationLink {
                            BlackoutCameraView().onDisappear { camera.stopSession() }
                        } label: {
                            bentoTile(
                                title: "Blackout Cam",
                                subtitle: "OLED Screen-Off · Proximity · HEVC",
                                icon: "video.fill",
                                tint: appearance.danger,
                                badge: camera.isRecording ? "REC" : nil
                            )
                        }

                        NavigationLink { AudioStudioView() } label: {
                            bentoTile(
                                title: "Audio Studio",
                                subtitle: "Lock-Screen Rec · Offline Speech STT",
                                icon: "waveform.circle.fill",
                                tint: appearance.accent,
                                badge: audio.isRecording ? "REC" : nil
                            )
                        }

                        NavigationLink { VisionOCRView() } label: {
                            bentoTile(
                                title: "Vision OCR",
                                subtitle: "Offline Neural Engine Text & Code Scan",
                                icon: "text.viewfinder",
                                tint: appearance.warning,
                                badge: nil
                            )
                        }

                        NavigationLink { NetCryptoLabView() } label: {
                            bentoTile(
                                title: "Net & Crypto Lab",
                                subtitle: "REST · WebSocket · LAN · JWT · Regex",
                                icon: "network",
                                tint: Color(hex: 0xC8A9FF),
                                badge: nil
                            )
                        }

                        Button {
                            container.selectedTab = 3
                        } label: {
                            bentoTile(
                                title: "Filza File Lab",
                                subtitle: "Code · Hex · Plist · SQLite · QuickLook",
                                icon: "folder.fill",
                                tint: appearance.warning,
                                badge: nil
                            )
                        }

                        NavigationLink { DiagnosticsCenterView() } label: {
                            bentoTile(
                                title: "Self-Test & Crash",
                                subtitle: "10 Runtime Probes · Telemetry · Fix Report",
                                icon: "checkmark.shield.fill",
                                tint: diagnostics.errorCount > 0 ? appearance.danger : appearance.accent,
                                badge: diagnostics.errorCount > 0 ? "\(diagnostics.errorCount) ERR" : "OK"
                            )
                        }
                    }
                }
                .padding(16)
            }
            .background(appearance.background)
            .navigationTitle("Workbench")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        container.showCommandPalette = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Open command palette")
                }
            }
        }
    }

    private func statusChip(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
    }

    private func bentoTile(title: String, subtitle: String, icon: String, tint: Color, badge: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.caption2.monospaced().weight(.bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(tint.opacity(0.16), in: Capsule())
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.text)
                    .multilineTextAlignment(.leading)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
        .padding(14)
        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(appearance.border, lineWidth: 0.75))
    }
}
