import Foundation
import AVFoundation
import Speech
import Combine

struct AudioClipItem: Identifiable, Equatable {
    var id: String { url.lastPathComponent }
    let url: URL
    let fileName: String
    let createdAt: Date
    let sizeBytes: Int64
    var durationSeconds: Double
}

@MainActor
final class AudioRecorderService: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var meterLevel: Float = 0
    @Published private(set) var clips: [AudioClipItem] = []
    @Published private(set) var playingClipID: String?
    @Published private(set) var isTranscribing = false
    @Published var lastTranscript = ""
    @Published private(set) var statusMessage = "Ready (Background lock-screen recording supported)"

    let audioDirURL: URL

    private let media: MediaSessionOwnership
    private let audit: AuditLogger
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var meterTimer: Timer?
    private var startDate: Date?
    private var startingRecording = false
    private var interruptionObserver: NSObjectProtocol?
    private var speechTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var speechTimeout: Task<Void, Never>?
    private var speechContinuation: CheckedContinuation<String, Error>?
    private var speechID: UUID?
    private var durationTask: Task<Void, Never>?

    init(workspace: WorkspaceStore, audit: AuditLogger, media: MediaSessionOwnership) {
        self.media = media
        self.audit = audit
        self.audioDirURL = workspace.rootURL.appendingPathComponent("Audio", isDirectory: true)
        super.init()
        if !FileManager.default.fileExists(atPath: audioDirURL.path) {
            try? FileManager.default.createDirectory(at: audioDirURL, withIntermediateDirectories: true)
        }
        observeInterruptions()
        refreshClips()
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        meterTimer?.invalidate()
        durationTask?.cancel()
    }

    func startRecording() async -> Bool {
        guard !isRecording else { return true }
        guard !startingRecording else { return false }
        startingRecording = true
        defer { startingRecording = false }
        let granted = await requestMicPermission()
        guard !Task.isCancelled else { return false }
        guard granted else {
            statusMessage = "Microphone permission denied"
            audit.log(.system, "Audio recorder mic denied", isError: true)
            return false
        }

        stopPlayback()
        guard media.acquire(.audio) else {
            statusMessage = "Close Blackout Cam before recording audio."
            return false
        }
        defer { if !isRecording { deactivateSession() } }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            let df = DateFormatter()
            df.dateFormat = "yyyyMMdd_HHmmss"
            let fileURL = audioDirURL.appendingPathComponent("REC_\(df.string(from: Date()))_\(UUID().uuidString.prefix(8)).m4a")

            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]

            let rec = try AVAudioRecorder(url: fileURL, settings: settings)
            rec.delegate = self
            rec.isMeteringEnabled = true
            guard rec.record() else {
                try? FileManager.default.removeItem(at: fileURL)
                statusMessage = "Could not start audio recording"
                return false
            }

            recorder = rec
            startDate = Date()
            elapsed = 0
            isRecording = true
            statusMessage = "Recording (safe to lock screen)"
            startMeterTimer()
            audit.log(.system, "Started audio recording", detail: fileURL.lastPathComponent)
            return true
        } catch {
            statusMessage = "Audio error: \(error.localizedDescription)"
            audit.log(.system, "Audio start failed", detail: error.localizedDescription, isError: true)
            return false
        }
    }

    func stopRecording() {
        guard let current = recorder else { return }
        current.stop()
        finishRecording(id: ObjectIdentifier(current), status: "Saved audio clip")
    }

    private func finishRecording(id: ObjectIdentifier, status: String) {
        guard let recorder, ObjectIdentifier(recorder) == id else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        self.recorder = nil
        if let startDate { elapsed = Date().timeIntervalSince(startDate) }
        startDate = nil
        isRecording = false
        meterLevel = 0
        statusMessage = status
        deactivateSession()
        refreshClips()
    }

    func togglePlayback(for clip: AudioClipItem) {
        guard !isRecording && !startingRecording else {
            statusMessage = "Stop recording before playing a clip."
            return
        }
        if playingClipID == clip.id { stopPlayback(); return }
        stopPlayback()
        guard media.acquire(.audio) else {
            statusMessage = "Close Blackout Cam before playing audio."
            return
        }
        do {
            try FileInspectorService.requireRegularFile(clip.url)
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: clip.url)
            p.delegate = self
            guard p.play() else { throw AudioError.playback }
            player = p
            playingClipID = clip.id
        } catch {
            deactivateSession()
            statusMessage = "Playback failed: \(error.localizedDescription)"
        }
    }

    func stopPlayback() {
        guard let player else { return }
        player.stop()
        self.player = nil
        playingClipID = nil
        deactivateSession()
    }

    private func deactivateSession() {
        guard media.owner == .audio else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        media.release(.audio)
    }

    func deleteClip(_ clip: AudioClipItem) {
        if playingClipID == clip.id { stopPlayback() }
        try? FileManager.default.removeItem(at: clip.url)
        audit.log(.system, "Deleted audio clip", detail: clip.fileName)
        refreshClips()
    }

    func transcribe(_ clip: AudioClipItem, localeIdentifier: String = "vi-VN") async throws -> String {
        guard !isTranscribing else { throw AudioError.busy }
        try FileInspectorService.requireRegularFile(clip.url)
        isTranscribing = true
        statusMessage = "Transcribing \(clip.fileName)…"
        defer { isTranscribing = false }
        do {
            guard await requestSpeechPermission() else { throw AudioError.permission }
            try Task.checkCancellation()
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
                  recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
                throw AudioError.offlineUnavailable(localeIdentifier)
            }
            let request = SFSpeechURLRecognitionRequest(url: clip.url)
            request.shouldReportPartialResults = false
            request.requiresOnDeviceRecognition = true
            let id = UUID()
            let transcript: String = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    guard !Task.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    speechID = id
                    speechContinuation = continuation
                    speechRecognizer = recognizer
                    speechTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                        let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
                        let failure = error?.localizedDescription
                        Task { @MainActor in
                            if let text { self?.finishSpeech(id, result: .success(text)) }
                            else if let failure { self?.finishSpeech(id, result: .failure(AudioError.recognition(failure))) }
                        }
                    }
                    speechTimeout = Task { [weak self] in
                        do {
                            try await Task.sleep(for: .seconds(90))
                            self?.finishSpeech(id, result: .failure(AudioError.timedOut))
                        } catch {}
                    }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.finishSpeech(id, result: .failure(CancellationError())) }
            }
            try Task.checkCancellation()
            guard !transcript.isEmpty else { throw AudioError.noSpeech }
            lastTranscript = transcript
            statusMessage = "Transcribed \(clip.fileName)"
            audit.log(.system, "Transcribed audio", detail: "\(clip.fileName) (\(transcript.count) chars)")
            return transcript
        } catch {
            statusMessage = Task.isCancelled ? "Transcription cancelled" : error.localizedDescription
            throw error
        }
    }

    private func finishSpeech(_ id: UUID, result: Result<String, Error>) {
        guard speechID == id, let continuation = speechContinuation else { return }
        speechID = nil
        speechContinuation = nil
        speechTimeout?.cancel()
        speechTimeout = nil
        if case .failure = result { speechTask?.cancel() }
        speechTask = nil
        speechRecognizer = nil
        continuation.resume(with: result)
    }

    private enum AudioError: LocalizedError {
        case permission, busy, offlineUnavailable(String), recognition(String), timedOut, noSpeech, playback
        var errorDescription: String? {
            switch self {
            case .permission: return "Speech Recognition permission denied."
            case .busy: return "Another transcription is active."
            case .offlineUnavailable(let locale): return "Offline speech recognition is unavailable for \(locale) on this device."
            case .recognition(let message): return "Transcription failed: \(message)"
            case .timedOut: return "Transcription timed out."
            case .noSpeech: return "No speech was recognized."
            case .playback: return "The player could not start."
            }
        }
    }

    func refreshClips() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: audioDirURL,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            clips = []
            return
        }

        let audioURLs = urls.filter {
            ["m4a", "wav", "mp3", "aac"].contains($0.pathExtension.lowercased())
                && (try? FileInspectorService.requireRegularFile($0)) != nil
        }
        let oldDurations = Dictionary(uniqueKeysWithValues: clips.map { ($0.url, $0.durationSeconds) })
        clips = audioURLs.map { url in
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            let cached = oldDurations[url] ?? 0
            return AudioClipItem(
                url: url,
                fileName: url.lastPathComponent,
                createdAt: vals?.creationDate ?? Date(),
                sizeBytes: Int64(vals?.fileSize ?? 0),
                durationSeconds: cached
            )
        }.sorted { $0.createdAt > $1.createdAt }

        durationTask?.cancel()
        durationTask = Task.detached(priority: .utility) { [weak self] in
            var durations: [URL: Double] = [:]
            for url in audioURLs where oldDurations[url, default: 0] == 0 {
                guard !Task.isCancelled else { return }
                let asset = AVURLAsset(url: url)
                if let cm = try? await asset.load(.duration) {
                    let s = CMTimeGetSeconds(cm)
                    durations[url] = s.isFinite ? s : 0
                }
            }
            guard !Task.isCancelled else { return }
            let snapshot = durations
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.clips = self.clips.map { item in
                    var updated = item
                    if let d = snapshot[item.url] { updated.durationSeconds = d }
                    return updated
                }
            }
        }
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let rec = self.recorder, let start = self.startDate else { return }
                rec.updateMeters()
                let db = rec.averagePower(forChannel: 0)
                let normalized = max(0, min(1, (db + 55) / 55))
                self.meterLevel = normalized
                self.elapsed = Date().timeIntervalSince(start)
            }
        }
    }

    private func observeInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let typeVal = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal),
                  type == .began else { return }
            Task { @MainActor in
                if self.isRecording {
                    self.audit.log(.system, "Audio interrupted by system — finalizing recording")
                    self.stopRecording()
                }
                self.stopPlayback()
            }
        }
    }

    private func requestMicPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    private func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }
}

extension AudioRecorderService: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let id = ObjectIdentifier(recorder)
        let status = flag ? "Saved \(recorder.url.lastPathComponent)" : "Recording interrupted"
        Task { @MainActor [weak self] in self?.finishRecording(id: id, status: status) }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        let id = ObjectIdentifier(recorder)
        let status = error?.localizedDescription ?? "Audio encoding failed."
        Task { @MainActor [weak self] in self?.finishRecording(id: id, status: status) }
    }
}

extension AudioRecorderService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.stopPlayback()
        }
    }
}
