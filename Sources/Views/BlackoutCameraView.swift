import SwiftUI
import AVFoundation
import AVKit

struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var videoPreviewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.videoPreviewLayer.session = session
    }
}

struct BlackoutCameraView: View {
    @EnvironmentObject private var camera: BlackoutCameraService
    @State private var showSettings = false
    private let appearance = DeckAppearance()

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .topLeading) {
                if camera.isSessionRunning && !(camera.isBlackoutActive && camera.settings.disablePreviewDuringBlackout) {
                    CameraPreviewRepresentable(session: camera.session)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                } else {
                    RoundedRectangle(cornerRadius: 20)
                        .fill(Color.black)
                        .overlay {
                            VStack(spacing: 10) {
                                Image(systemName: camera.isRecording ? "record.circle" : "video.slash.fill")
                                    .font(.system(size: 36))
                                    .foregroundStyle(camera.isRecording ? appearance.danger : .secondary)
                                Text(camera.statusMessage)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(camera.isRecording ? appearance.danger : appearance.accent)
                        .frame(width: 8, height: 8)
                    Text(camera.isRecording ? formatDuration(camera.recordingElapsed) : camera.statusMessage)
                        .font(.caption.monospaced().weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Spacer()
                    Text("\(camera.settings.quality.label) · \(camera.settings.frameRate)fps")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(12)
            }
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(appearance.border, lineWidth: 0.75))
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 14)

            // Quick Toggles Strip
            HStack(spacing: 8) {
                Toggle("Nền đen", isOn: $camera.settings.autoBlackoutOnRecord)
                    .toggleStyle(.button)
                    .tint(appearance.accent)
                    .onChange(of: camera.settings.autoBlackoutOnRecord) { _, _ in camera.saveSettings() }

                Toggle("Tiệm cận", isOn: $camera.settings.useProximitySensor)
                    .toggleStyle(.button)
                    .tint(appearance.info)
                    .onChange(of: camera.settings.useProximitySensor) { _, _ in camera.saveSettings() }

                Spacer(minLength: 4)

                Picker("Ống kính", selection: $camera.settings.lens) {
                    ForEach(CameraLensChoice.allCases) { lens in
                        Text(lens.label).tag(lens)
                    }
                }
                .pickerStyle(.menu)
                .tint(appearance.text)
                .onChange(of: camera.settings.lens) { _, _ in camera.saveSettings() }
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 14)

            // Primary Shutter Deck
            HStack(spacing: 28) {
                Button {
                    if camera.isBlackoutActive { camera.exitBlackout() }
                    else { camera.enterBlackout() }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "moon.fill").font(.title3)
                        Text("Nền đen").font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(appearance.text)
                    .frame(width: 72, height: 56)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appearance.border, lineWidth: 0.75))
                }

                Button {
                    Task { await camera.toggleRecording() }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.9), lineWidth: 4)
                            .frame(width: 76, height: 76)
                        if camera.isRecording {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(appearance.danger)
                                .frame(width: 30, height: 30)
                        } else {
                            Circle()
                                .fill(appearance.danger)
                                .frame(width: 60, height: 60)
                        }
                    }
                }
                .accessibilityLabel(camera.isRecording ? "Stop recording" : "Start recording")

                Button {
                    showSettings = true
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3").font(.title3)
                        Text(camera.settings.quality.label).font(.caption2.monospaced().weight(.medium))
                    }
                    .foregroundStyle(appearance.text)
                    .frame(width: 72, height: 56)
                    .background(appearance.panel, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appearance.border, lineWidth: 0.75))
                }
            }
            .padding(.vertical, 4)

            Text("Trên iPhone có nút Camera Control, nhấn nút để bật/tắt ghi. Chế độ nền đen: nhấn 3 lần, giữ 1,5 giây hoặc bấm Hiện giao diện. Khóa bằng nút nguồn sẽ dừng và lưu video an toàn.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background(appearance.background)
        .navigationTitle("Camera nền đen")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            _ = await camera.requestPermissionsAndStart()
        }
        .onCameraCaptureEvent { event in
            if event.phase == .ended && !camera.isBlackoutActive {
                Task { await camera.toggleRecording() }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Định dạng ghi") {
                        Picker("Ống kính", selection: $camera.settings.lens) {
                            ForEach(CameraLensChoice.allCases) { l in Text(l.label).tag(l) }
                        }
                        Picker("Độ phân giải", selection: $camera.settings.quality) {
                            ForEach(VideoQualityChoice.allCases) { q in Text(q.label).tag(q) }
                        }
                        Picker("Tốc độ khung hình", selection: $camera.settings.frameRate) {
                            Text("30 FPS").tag(30)
                            Text("60 FPS").tag(60)
                        }
                        Toggle("Ghi âm micro", isOn: $camera.settings.recordAudio)
                    }
                    Section("Tắt màn hình & hành vi Vault") {
                        Toggle("Tự tắt màn hình OLED khi ghi", isOn: $camera.settings.autoBlackoutOnRecord)
                        Toggle("Dùng cảm biến tiệm cận để tắt màn hình", isOn: $camera.settings.useProximitySensor)
                        Toggle("Ẩn lớp xem trước khi nền đen", isOn: $camera.settings.disablePreviewDuringBlackout)
                        Toggle("Tự động lưu vào Ảnh", isOn: $camera.settings.autoSaveToPhotos)
                        Toggle("Phản hồi rung", isOn: $camera.settings.hapticFeedback)
                    }
                }
                .navigationTitle("Cấu hình camera")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Xong") {
                            camera.saveSettings()
                            showSettings = false
                        }
                    }
                }
            }
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let mins = Int(t) / 60
        let secs = Int(t) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

struct BlackoutCurtainOverlay: View {
    @EnvironmentObject private var camera: BlackoutCameraService
    @State private var showSubtleHint = false
    @State private var tapTimestamps: [Date] = []
    @State private var hideHintWork: DispatchWorkItem?

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    handleSingleTap()
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 1.5).onEnded { _ in
                        camera.exitBlackout()
                    }
                )

            if showSubtleHint {
                VStack(spacing: 14) {
                    Spacer()
                    VStack(spacing: 5) {
                        Text(camera.isRecording ? "ĐANG GHI" : "NỀN ĐEN OLED")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(white: 0.28))
                        Text("Nhấn 3 lần hoặc giữ 1,5 giây để đánh thức")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color(white: 0.22))
                    }
                    Button {
                        camera.exitBlackout()
                    } label: {
                        Label("Hiện giao diện", systemImage: "sun.max")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(Color(white: 0.45))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Color(white: 0.1), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color(white: 0.2), lineWidth: 0.5))
                    }
                    .padding(.bottom, 48)
                }
                .transition(.opacity)
            }
        }
        .onCameraCaptureEvent { event in
            if event.phase == .ended && camera.isBlackoutActive {
                Task { await camera.toggleRecording() }
            }
        }
    }

    private func handleSingleTap() {
        let now = Date()
        tapTimestamps = tapTimestamps.filter { now.timeIntervalSince($0) < 0.85 }
        tapTimestamps.append(now)
        if tapTimestamps.count >= 3 {
            tapTimestamps.removeAll()
            hideHintWork?.cancel()
            camera.exitBlackout()
            return
        }
        showSubtleHint = true
        hideHintWork?.cancel()
        let work = DispatchWorkItem { showSubtleHint = false }
        hideHintWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}
