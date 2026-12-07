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
            // Live Recorder Deck
            VStack(spacing: 14) {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(audio.isRecording ? appearance.danger : appearance.accent)
                            .frame(width: 8, height: 8)
                        Text(audio.statusMessage)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("STT", selection: $locale) {
                        Text("VN").tag("vi-VN")
                        Text("EN").tag("en-US")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 96)
                }

                Text(formatDuration(audio.elapsed))
                    .font(.largeTitle.monospaced().weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(audio.isRecording ? appearance.danger : appearance.text)

                // Live Audio Meter Bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(appearance.background)
                        Capsule()
                            .fill(audio.isRecording ? appearance.danger : appearance.accent)
                            .frame(width: max(8, geo.size.width * CGFloat(audio.meterLevel)))
                            .animation(.linear(duration: 0.09), value: audio.meterLevel)
                    }
                }
                .frame(height: 8)

                Button {
                    Task {
                        if audio.isRecording { audio.stopRecording() }
                        else { _ = await audio.startRecording() }
                    }
                } label: {
                    Label(audio.isRecording ? "Stop & Save Audio" : "Start Background Recording", systemImage: audio.isRecording ? "stop.fill" : "mic.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(audio.isRecording ? appearance.danger : appearance.accent, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(16)
            .background(appearance.panel)
            .overlay(alignment: .bottom) { Divider().overlay(appearance.border) }

            if !audio.lastTranscript.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("TRANSCRIPT")
                            .font(.caption2.monospaced().weight(.bold))
                            .foregroundStyle(appearance.info)
                        Spacer()
                        Button("Copy") { UIPasteboard.general.string = audio.lastTranscript }
                            .font(.caption2.weight(.semibold))
                        Button("Send to Agent") {
                            let text = "Summarize and extract action items from this audio transcript:\n\n\(audio.lastTranscript)"
                            container.addToAgentDraft(text)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appearance.accent)
                    }
                    ScrollView {
                        Text(audio.lastTranscript)
                            .font(.footnote)
                            .foregroundStyle(appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 90)
                }
                .padding(12)
                .background(appearance.background)
                .overlay(alignment: .bottom) { Divider().overlay(appearance.border) }
            }

            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(appearance.panel)
                Section("Saved Audio Clips (\(audio.clips.count))") {
                    if audio.clips.isEmpty {
                        Text("No recordings yet. Background audio recording continues even after locking your iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .listRowBackground(appearance.panel)
                    } else {
                        ForEach(audio.clips) { clip in
                            HStack(spacing: 12) {
                                Button {
                                    audio.togglePlayback(for: clip)
                                } label: {
                                    Image(systemName: audio.playingClipID == clip.id ? "stop.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(appearance.accent)
                                }
                                .buttonStyle(.borderless)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clip.fileName)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .foregroundStyle(appearance.text)
                                    Text(String(format: "%.1fs · %.2f MB", clip.durationSeconds, Double(clip.sizeBytes) / 1_048_576.0))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    transcription = Task {
                                        _ = try? await audio.transcribe(clip, localeIdentifier: locale)
                                        if !Task.isCancelled { transcription = nil }
                                    }
                                } label: {
                                    Image(systemName: "text.bubble")
                                        .foregroundStyle(appearance.info)
                                }
                                .buttonStyle(.borderless)
                                .disabled(transcription != nil || audio.isTranscribing)
                                .accessibilityLabel("Transcribe audio")

                                ShareLink(item: clip.url) {
                                    Image(systemName: "square.and.arrow.up")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .listRowBackground(appearance.panel)
                            .swipeActions {
                                Button("Delete", role: .destructive) { audio.deleteClip(clip) }
                            }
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

    private func formatDuration(_ t: TimeInterval) -> String {
        let mins = Int(t) / 60
        let secs = Int(t) % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
