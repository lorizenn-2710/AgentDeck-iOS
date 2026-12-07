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
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 285 : 148), spacing: 12)]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    telemetryStrip
                    primaryPackageCard
                    Text("TRUNG TÂM CÔNG CỤ")
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    moduleGrid
                }
                .padding(16)
            }
            .background(appearance.background)
            .navigationTitle("Công cụ")
            .navigationBarTitleDisplayMode(.inline)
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

    private var telemetryStrip: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            statusChip(
                title: "Python 3.13",
                value: "\(container.pythonRuntime.pipList().count) gói pip",
                tint: appearance.warning
            )
            statusChip(
                title: "Máy chủ Web",
                value: webServer.isRunning ? ":\(webServer.port)" : "Đang tắt",
                tint: webServer.isRunning ? appearance.accent : .secondary
            )
            statusChip(
                title: "Âm thanh",
                value: audio.isRecording ? "ĐANG THU" : "\(audio.clips.count) bản",
                tint: audio.isRecording ? appearance.danger : appearance.info
            )
        }
    }

    private var primaryPackageCard: some View {
        NavigationLink {
            AgentsPluginsView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "shippingbox.fill")
                    .font(.title2)
                    .foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(appearance.accent, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kho Gói, PyPI, Skills & AI")
                        .font(.headline)
                        .foregroundStyle(appearance.text)
                    Text("\(container.agents.count) Trợ lý AI · \(container.plugins.count) JS Plugin · Cài pip/apt")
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
    }

    private var moduleGrid: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            NavigationLink { WebStudioView() } label: {
                bentoTile(
                    title: "Trình duyệt & Web",
                    subtitle: "Tìm kiếm web · Xem HTML/JS · DevTools · HTTP",
                    icon: "globe",
                    tint: appearance.info,
                    badge: webServer.isRunning ? "CHẠY" : nil
                )
            }

            NavigationLink {
                BlackoutCameraView().onDisappear { camera.stopSession() }
            } label: {
                bentoTile(
                    title: "Camera Nền Đen",
                    subtitle: "Quay ẩn OLED đen · Tiệm cận · Phím âm lượng",
                    icon: "video.fill",
                    tint: appearance.danger,
                    badge: camera.isRecording ? "QUAY" : nil
                )
            }

            NavigationLink { AudioStudioView() } label: {
                bentoTile(
                    title: "Phòng thu Âm",
                    subtitle: "Ghi âm nền · Chuyển giọng nói thành chữ",
                    icon: "waveform.circle.fill",
                    tint: appearance.accent,
                    badge: audio.isRecording ? "THU" : nil
                )
            }

            NavigationLink { VisionOCRView() } label: {
                bentoTile(
                    title: "Quét chữ OCR",
                    subtitle: "Trích xuất chữ Việt/Anh & Code ngoại tuyến",
                    icon: "text.viewfinder",
                    tint: appearance.warning,
                    badge: nil
                )
            }

            NavigationLink { NetCryptoLabView() } label: {
                bentoTile(
                    title: "Mạng & Mã hóa",
                    subtitle: "REST API · WebSocket · Quét LAN · JWT · Regex",
                    icon: "network",
                    tint: Color(hex: 0xC8A9FF),
                    badge: nil
                )
            }

            Button {
                container.selectedTab = 3
            } label: {
                bentoTile(
                    title: "Tệp tin Filza",
                    subtitle: "Soạn Code · Hex · Plist · SQLite · Xem nhanh",
                    icon: "folder.fill",
                    tint: appearance.warning,
                    badge: nil
                )
            }

            NavigationLink { DiagnosticsCenterView() } label: {
                bentoTile(
                    title: "Tự kiểm & Lỗi",
                    subtitle: "10 bài test hệ thống · Xuất báo cáo sửa lỗi",
                    icon: "checkmark.shield.fill",
                    tint: diagnostics.errorCount > 0 ? appearance.danger : appearance.accent,
                    badge: diagnostics.errorCount > 0 ? "\(diagnostics.errorCount) LỖI" : "ỔN"
                )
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
