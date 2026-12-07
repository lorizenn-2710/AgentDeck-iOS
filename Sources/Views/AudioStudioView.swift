import SwiftUI
import UIKit

struct AudioStudioView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var audio: AudioRecorderService
    @State private var locale = "vi-VN"
    @State private var transcription: Task<Void, Never>?
    private var appearance = DeckAppearance()

    var body: some View {
        List {
            Section {
                recorderDeck
                if !audio.lastTranscript.isEmpty { transcriptCard }
            }
            .listRowBackground(appearance.panel)
            Section("Saved Audio Clips (\(audio.clips.count))") {
                if audio.clips.isEmpty {
                    Text("No recordings yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(appearance.panel)
                }
                ForEach(audio.clips) { clip in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(clip.fileName)
                            .font(.subheadline.monospaced().weight(.semibold))
                            .foregroundStyle(appearance.text)
                        Text(String(format: "%.1fs · %.2f MB", clip.durationSeconds, Double(clip.sizeBytes) / 1_048_576))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        clipActions(clip)
                    }
                    .listRowBackground(appearance.panel)
                    .swipeActions {
                        Button("Delete", role: .destructive) { audio.deleteClip(clip) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(appearance.background)
        .navigationTitle("Audio Studio")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { audio.refreshClips() }
        .onDisappear {
            transcription?.cancel()
            transcription = nil
            audio.stopPlayback()
        }
    }

    private var recorderDeck: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(audio.statusMessage)
                .font(.subheadline)
                .foregroundStyle(audio.isRecording ? appearance.danger : .secondary)
            Text(formatDuration(audio.elapsed))
                .font(.largeTitle.monospaced().weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(audio.isRecording ? appearance.danger : appearance.text)
            ProgressView(value: Double(audio.meterLevel))
                .tint(audio.isRecording ? appearance.danger : appearance.accent)
                .accessibilityLabel("Microphone level")
            Button {
                Task {
                    if audio.isRecording { audio.stopRecording() }
                    else { _ = await audio.startRecording() }
                }
            } label: {
                Label(audio.isRecording ? "Stop & Save Audio" : "Start Background Recording",
                      systemImage: audio.isRecording ? "stop.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(.borderless)
            .background(audio.isRecording ? appearance.danger : appearance.accent, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.black)
            Picker("Transcription language", selection: $locale) {
                Text("Tiếng Việt").tag("vi-VN")
                Text("English").tag("en-US")
            }
        }
    }

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Transcript")
                .font(.headline)
                .foregroundStyle(appearance.text)
            Text(audio.lastTranscript)
                .font(.body)
                .textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack { transcriptActions }
                VStack(alignment: .leading) { transcriptActions }
            }
        }
    }

    @ViewBuilder
    private var transcriptActions: some View {
        Button("Send to Agent", systemImage: "arrow.up.right") {
            container.addToAgentDraft("Summarize and extract action items from this audio transcript:\n\n" + audio.lastTranscript)
        }
        .buttonStyle(.borderless)
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = audio.lastTranscript }
            .buttonStyle(.borderless)
    }

    private func clipActions(_ clip: AudioClipItem) -> some View {
        HStack(spacing: 16) {
            Button {
                audio.togglePlayback(for: clip)
            } label: {
                Image(systemName: audio.playingClipID == clip.id ? "stop.circle.fill" : "play.circle.fill")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(audio.isRecording)
            .accessibilityLabel(audio.playingClipID == clip.id ? "Stop playback" : "Play audio")
            Button {
                transcription = Task {
                    _ = try? await audio.transcribe(clip, localeIdentifier: locale)
                    if !Task.isCancelled { transcription = nil }
                }
            } label: {
                Image(systemName: "text.bubble")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(transcription != nil || audio.isTranscribing)
            .accessibilityLabel("Transcribe audio")
            ShareLink(item: clip.url) {
                Image(systemName: "square.and.arrow.up")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Share clip")
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let mins = Int(t) / 60
        let secs = Int(t) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
