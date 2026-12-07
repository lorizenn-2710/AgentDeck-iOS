import Foundation
import AVFoundation
import Photos
import Combine
import UIKit

@MainActor
final class BlackoutCameraService: NSObject, ObservableObject {
    @Published var settings: CameraSettings
    @Published private(set) var isSessionRunning = false
    @Published private(set) var isRecording = false
    @Published var isBlackoutActive = false
    @Published private(set) var recordingElapsed: TimeInterval = 0
    @Published private(set) var statusMessage = "Idle"
    @Published private(set) var lastSavedURL: URL?
    @Published private(set) var recordings: [RecordingItem] = []

    nonisolated(unsafe) let session = AVCaptureSession()

    private nonisolated(unsafe) let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "com.astrix.agentdeck.camera.session")
    private let workspace: WorkspaceStore
    private let audit: AuditLogger
    private let brightness: BrightnessController
    private let media: MediaSessionOwnership

    private var timer: Timer?
    private var recordingStartDate: Date?
    private var isConfigured = false
    private var startingRecording = false
    private var sceneGeneration = 0

    init(workspace: WorkspaceStore, audit: AuditLogger, brightness: BrightnessController, media: MediaSessionOwnership) {
        self.workspace = workspace
        self.audit = audit
        self.brightness = brightness
        self.media = media
        self.settings = workspace.loadJSON(CameraSettings.self, fileName: "camera_settings.json") ?? CameraSettings()
        super.init()
        setupNotifications()
        refreshRecordings()
    }

    func saveSettings() {
        workspace.saveJSON(settings, fileName: "camera_settings.json")
        if isConfigured && !isRecording && !startingRecording {
            reconfigureSession()
        }
    }

    func requestPermissionsAndStart() async -> Bool {
        let generation = sceneGeneration
        let videoGranted = await requestMediaPermission(for: .video)
        guard videoGranted else {
            statusMessage = "Camera permission denied"
            audit.log(.camera, "Camera permission denied", isError: true)
            return false
        }
        if settings.recordAudio {
            _ = await requestMediaPermission(for: .audio)
        }
        guard generation == sceneGeneration, !Task.isCancelled,
              UIApplication.shared.applicationState == .active else { return false }
        guard media.acquire(.camera) else {
            statusMessage = "Stop Audio Studio recording or playback to open Camera."
            return false
        }
        sceneGeneration += 1
        configureIfNeeded()
        startSession()
        return true
    }

    private func requestMediaPermission(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: mediaType) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func configureIfNeeded() {
        guard !isConfigured else { return }
        isConfigured = true
        reconfigureSession()
    }

    func reconfigureSession() {
        let currentSettings = settings
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            defer { self.session.commitConfiguration() }

            for input in self.session.inputs {
                self.session.removeInput(input)
            }

            let targetPreset: AVCaptureSession.Preset = (currentSettings.quality == .uhd4K) ? .hd4K3840x2160 : .hd1920x1080
            if self.session.canSetSessionPreset(targetPreset) {
                self.session.sessionPreset = targetPreset
            } else {
                self.session.sessionPreset = .high
            }

            if let videoDevice = self.selectCamera(for: currentSettings.lens),
               let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
               self.session.canAddInput(videoInput) {
                self.session.addInput(videoInput)
                self.configureFrameRate(device: videoDevice, desiredFPS: currentSettings.frameRate)
            }

            if currentSettings.recordAudio,
               let audioDevice = AVCaptureDevice.default(for: .audio),
               let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
               self.session.canAddInput(audioInput) {
                self.session.addInput(audioInput)
            }

            if !self.session.outputs.contains(self.movieOutput), self.session.canAddOutput(self.movieOutput) {
                self.session.addOutput(self.movieOutput)
            }

            if let connection = self.movieOutput.connection(with: .video) {
                if connection.isVideoStabilizationSupported {
                    connection.preferredVideoStabilizationMode = .auto
                }
                if self.movieOutput.availableVideoCodecTypes.contains(.hevc) {
                    self.movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
                }
            }
        }
    }

    private nonisolated func selectCamera(for choice: CameraLensChoice) -> AVCaptureDevice? {
        switch choice {
        case .backWide:
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        case .backUltraWide:
            return AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        case .front:
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
    }

    private nonisolated func configureFrameRate(device: AVCaptureDevice, desiredFPS: Int) {
        let target = Double(desiredFPS)
        let supported = device.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= target && target <= $0.maxFrameRate
        }
        guard supported else { return }
        do {
            try device.lockForConfiguration()
            let duration = CMTime(value: 1, timescale: CMTimeScale(desiredFPS))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {
            // Keep default device framerate
        }
    }

    private func startSession() {
        let generation = sceneGeneration
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            let running = self.session.isRunning
            Task { @MainActor in
                guard self.sceneGeneration == generation else { return }
                self.isSessionRunning = running
                self.statusMessage = self.isRecording ? "Recording" : (running ? "Camera Ready" : "Camera unavailable")
                if !running { self.media.release(.camera) }
            }
        }
    }

    func stopSession() {
        sceneGeneration += 1
        let generation = sceneGeneration
        if isRecording {
            stopRecording()
        }
        exitBlackout()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            Task { @MainActor in
                guard generation == self.sceneGeneration else { return }
                self.media.release(.camera)
                self.isSessionRunning = false
                if !self.isRecording { self.statusMessage = "Idle" }
            }
        }
    }

    func toggleRecording(forceBlackout: Bool? = nil) async {
        if isRecording {
            stopRecording()
        } else {
            await startRecording(forceBlackout: forceBlackout)
        }
    }

    func startRecording(forceBlackout: Bool? = nil) async {
        guard !isRecording, !startingRecording else { return }
        startingRecording = true
        defer { startingRecording = false }
        guard await requestPermissionsAndStart() else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let fileName = "VID_\(formatter.string(from: Date()))_\(UUID().uuidString.prefix(8)).mov"
        let outputURL = workspace.recordingsURL.appendingPathComponent(fileName)

        let shouldBlackout = forceBlackout ?? settings.autoBlackoutOnRecord
        if shouldBlackout {
            enterBlackout()
        }
        if settings.useProximitySensor {
            UIDevice.current.isProximityMonitoringEnabled = true
        }
        if settings.hapticFeedback {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        recordingStartDate = Date()
        recordingElapsed = 0
        isRecording = true
        statusMessage = shouldBlackout ? "Recording (OLED Blackout)" : "Recording"
        startTimer()

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            guard self.session.isRunning, self.movieOutput.connection(with: .video)?.isActive == true else {
                Task { @MainActor in
                    self.isRecording = false
                    self.stopTimer()
                    self.exitBlackout()
                    UIDevice.current.isProximityMonitoringEnabled = false
                    self.statusMessage = "Camera is unavailable."
                }
                return
            }
            if !self.movieOutput.isRecording {
                self.movieOutput.startRecording(to: outputURL, recordingDelegate: self)
            }
        }

        audit.log(.camera, "Started video recording", detail: "\(fileName) | blackout=\(shouldBlackout)")
    }

    func stopRecording() {
        guard isRecording else { return }
        stopTimer()
        UIDevice.current.isProximityMonitoringEnabled = false
        exitBlackout()

        if settings.hapticFeedback {
            let gen = UINotificationFeedbackGenerator()
            gen.notificationOccurred(.success)
        }

        statusMessage = "Finalizing video..."
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
        }
    }

    func enterBlackout() {
        isBlackoutActive = true
        brightness.enterBlackout()
    }

    func exitBlackout() {
        isBlackoutActive = false
        brightness.restoreIfNeeded()
    }

    func handleAppResignActive() {
        if isRecording { audit.log(.camera, "App moved to background or locked. Finalizing recording.") }
        stopSession()
        UIDevice.current.isProximityMonitoringEnabled = false
    }

    func refreshRecordings() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: workspace.recordingsURL,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            recordings = []
            return
        }

        let videoURLs = urls.filter { ["mov", "mp4"].contains($0.pathExtension.lowercased()) }
        let initialItems: [RecordingItem] = videoURLs.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            let existingDuration = recordings.first(where: { $0.url == url })?.durationSeconds ?? 0
            return RecordingItem(
                url: url,
                fileName: url.lastPathComponent,
                createdAt: values?.creationDate ?? Date(),
                sizeBytes: Int64(values?.fileSize ?? 0),
                durationSeconds: existingDuration
            )
        }.sorted { $0.createdAt > $1.createdAt }

        recordings = initialItems

        Task.detached(priority: .utility) {
            var loadedDurations: [URL: Double] = [:]
            for url in videoURLs {
                let asset = AVURLAsset(url: url)
                if let cmDuration = try? await asset.load(.duration) {
                    let secs = CMTimeGetSeconds(cmDuration)
                    loadedDurations[url] = secs.isFinite ? secs : 0
                }
            }
            let snapshot = loadedDurations
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.recordings = self.recordings.map { item in
                    var updated = item
                    if let d = snapshot[item.url] { updated.durationSeconds = d }
                    return updated
                }
            }
        }
    }

    func deleteRecording(_ item: RecordingItem) {
        try? FileManager.default.removeItem(at: item.url)
        audit.log(.camera, "Deleted recording", detail: item.fileName)
        refreshRecordings()
    }

    func exportToPhotos(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    self.audit.log(.camera, "Photo Library permission denied", isError: true)
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { success, error in
                Task { @MainActor in
                    if success {
                        self.audit.log(.camera, "Exported video to Photos", detail: url.lastPathComponent)
                    } else {
                        self.audit.log(.camera, "Photos export failed", detail: error?.localizedDescription ?? "Unknown", isError: true)
                    }
                }
            }
        }
    }

    func statusSummaryJSON() -> String {
        let payload: [String: Any] = [
            "session_running": isSessionRunning,
            "is_recording": isRecording,
            "blackout_active": isBlackoutActive,
            "elapsed_seconds": Int(recordingElapsed),
            "lens": settings.lens.rawValue,
            "quality": settings.quality.rawValue,
            "fps": settings.frameRate,
            "proximity_sensor_enabled": settings.useProximitySensor,
            "recordings_count": recordings.count,
            "last_saved": lastSavedURL?.lastPathComponent ?? ""
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let start = self.recordingStartDate else { return }
                self.recordingElapsed = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let self = self else { return }
            let rawReason = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            let reason = rawReason.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
            Task { @MainActor in
                self.audit.log(.camera, "AVCaptureSession interrupted", detail: "reason=\(String(describing: reason))")
                if self.isRecording {
                    self.stopRecording()
                }
            }
        }
    }
}

extension BlackoutCameraService: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        Task { @MainActor in
            self.isRecording = false
            self.stopTimer()
            self.UIDeviceProximityOff()
            self.exitBlackout()

            if let error = error {
                let nsErr = error as NSError
                let successfullyFinished = (nsErr.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
                if !successfullyFinished {
                    self.statusMessage = "Recording error: \(error.localizedDescription)"
                    self.audit.log(.camera, "Recording finished with error", detail: error.localizedDescription, isError: true)
                    self.refreshRecordings()
                    return
                }
            }

            self.lastSavedURL = outputFileURL
            self.statusMessage = "Saved \(outputFileURL.lastPathComponent)"
            self.audit.log(.camera, "Saved recording", detail: outputFileURL.lastPathComponent)
            if self.settings.autoSaveToPhotos {
                self.exportToPhotos(outputFileURL)
            }
            self.refreshRecordings()
        }
    }

    @MainActor
    private func UIDeviceProximityOff() {
        UIDevice.current.isProximityMonitoringEnabled = false
    }
}
