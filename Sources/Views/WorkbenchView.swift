import SwiftUI

struct WorkbenchView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var webServer: WebDevServerService
    @EnvironmentObject private var audio: AudioRecorderService
    @EnvironmentObject private var camera: BlackoutCameraService
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    @State private var pipCount = 0
    private let appearance = DeckAppearance()

    var body: some View {
        NavigationStack {
            List {
                systemStatusSection
                linuxEnvironmentSection
                packageHubSection
                toolsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Công cụ")
            .navigationBarTitleDisplayMode(.large)
            .task {
                let runtime = container.pythonRuntime
                pipCount = await Task.detached(priority: .utility) { runtime.pipList().count }.value
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        container.showCommandPalette = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Mở bảng lệnh nhanh")
                }
            }
        }
    }

    private var systemStatusSection: some View {
        Section("Trạng thái hệ thống") {
            LabeledContent("Python 3.13") {
                Text("\(pipCount) gói pip")
                    .foregroundStyle(.orange)
                    .font(.subheadline.monospacedDigit())
            }
            LabeledContent("Máy chủ Web") {
                Text(webServer.isRunning ? "Đang chạy :\(webServer.port)" : "Đang tắt")
                    .foregroundStyle(webServer.isRunning ? .green : .secondary)
                    .font(.subheadline.monospacedDigit())
            }
            LabeledContent("Âm thanh") {
                Text(audio.isRecording ? "Đang ghi âm" : "\(audio.clips.count) bản ghi")
                    .foregroundStyle(audio.isRecording ? .red : .secondary)
                    .font(.subheadline.monospacedDigit())
            }
        }
    }

    private var linuxEnvironmentSection: some View {
        Section("Môi trường Linux (giả lập)") {
            NavigationLink {
                LinuxEnvironmentsView(manager: container.linux)
            } label: {
                toolRow(
                    title: "Alpine i386 & Debian",
                    subtitle: "apt/apt-get → apk · chạy gói Linux trong máy · native khi có bản iOS",
                    icon: "cpu",
                    tint: .teal,
                    badge: container.linux.defaultEnvironment?.name
                )
            }
            if let env = container.linux.defaultEnvironment {
                LabeledContent("Mặc định") {
                    Text(env.name)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var packageHubSection: some View {
        Section("Kho Gói & Trợ lý AI") {
            NavigationLink {
                AgentsPluginsView()
            } label: {
                toolRow(
                    title: "Kho Gói, PyPI, Skills & AI",
                    subtitle: "\(container.agents.count) Trợ lý · \(container.plugins.count) JS Plugin · Cài pip/PyPI thuần Python",
                    icon: "shippingbox.fill",
                    tint: .green,
                    badge: nil
                )
            }
        }
    }

    private var toolsSection: some View {
        Section("Công cụ chuyên sâu") {
            NavigationLink {
                WebStudioView()
            } label: {
                toolRow(
                    title: "Trình duyệt & Web",
                    subtitle: "Tìm kiếm web · Xem HTML/JS · DevTools · HTTP",
                    icon: "globe",
                    tint: .blue,
                    badge: webServer.isRunning ? "CHẠY" : nil
                )
            }

            NavigationLink {
                BlackoutCameraView().onDisappear { camera.stopSession() }
            } label: {
                toolRow(
                    title: "Camera Nền Đen",
                    subtitle: "Quay ẩn OLED đen · Tiệm cận · Phím âm lượng",
                    icon: "video.fill",
                    tint: .red,
                    badge: camera.isRecording ? "QUAY" : nil
                )
            }

            NavigationLink {
                AudioStudioView()
            } label: {
                toolRow(
                    title: "Phòng thu Âm",
                    subtitle: "Ghi âm nền · Chuyển giọng nói thành chữ",
                    icon: "waveform",
                    tint: .green,
                    badge: audio.isRecording ? "THU" : nil
                )
            }

            NavigationLink {
                VisionOCRView()
            } label: {
                toolRow(
                    title: "Quét chữ OCR",
                    subtitle: "Trích xuất chữ Việt/Anh & Code ngoại tuyến",
                    icon: "text.viewfinder",
                    tint: .orange,
                    badge: nil
                )
            }

            NavigationLink {
                NetCryptoLabView()
            } label: {
                toolRow(
                    title: "Mạng & Mã hóa",
                    subtitle: "REST API · WebSocket · Quét LAN · JWT · Regex",
                    icon: "network",
                    tint: .purple,
                    badge: nil
                )
            }

            Button {
                container.selectedTab = 3
            } label: {
                toolRow(
                    title: "Tệp tin",
                    subtitle: "Soạn Code · Hex · Plist · SQLite · Xem nhanh",
                    icon: "folder.fill",
                    tint: .yellow,
                    badge: nil
                )
            }
            .foregroundStyle(.primary)

            NavigationLink {
                DiagnosticsCenterView()
            } label: {
                toolRow(
                    title: "Tự kiểm & Lỗi",
                    subtitle: "Tự kiểm tra theo tầng · Xuất ZIP chẩn đoán",
                    icon: "checkmark.shield.fill",
                    tint: diagnostics.errorCount > 0 ? .red : appearance.accent,
                    badge: diagnostics.errorCount > 0 ? "\(diagnostics.errorCount) LỖI" : nil
                )
            }
        }
    }

    private func toolRow(title: String, subtitle: String, icon: String, tint: Color, badge: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.15), in: Capsule())
            }
        }
        .padding(.vertical, 2)
    }
}
