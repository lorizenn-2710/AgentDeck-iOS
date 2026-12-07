import SwiftUI
import UIKit

struct TerminalView: View {
    @EnvironmentObject private var shell: TermuxShellEngine
    @EnvironmentObject private var container: AppContainer
    @State private var input = ""
    @State private var historyIndex: Int?
    @State private var candidates: [String] = []
    @State private var message: String?
    @FocusState private var focused: Bool
    private var appearance = DeckAppearance()
    private var macros = ExtraKeyStorage()
    private var latestOutput: String { shell.lines.last(where: { !$0.isCommand && !$0.text.isEmpty })?.text ?? "" }
    private var latestCommand: String { shell.lines.last(where: \.isCommand)?.text ?? "" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if shell.replMode != .shell {
                    replBanner
                }
                transcript
                if !candidates.isEmpty {
                    completionStrip
                }
                Divider().overlay(appearance.border)
                extraKeys
                composer
            }
            .background(appearance.background)
            .foregroundStyle(appearance.text)
            .navigationTitle("Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if container.terminalTask != nil {
                        Button {
                            container.terminalTask?.cancel()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appearance.danger)
                        }
                        .accessibilityLabel("Stop running command")
                    }
                    Menu("Terminal actions", systemImage: "ellipsis.circle") {
                        Button("Copy Command", systemImage: "terminal") { UIPasteboard.general.string = latestCommand }
                        Button("Copy Output", systemImage: "doc.on.doc") { UIPasteboard.general.string = latestOutput }
                            .keyboardShortcut("c", modifiers: [.command, .shift])
                        Button("Copy All", systemImage: "doc.on.doc.fill") { UIPasteboard.general.string = shell.lines.map(\.text).joined(separator: "\n") }
                        Divider()
                        Button("Paste Text", systemImage: "doc.on.clipboard") { pasteText() }
                        Button("Paste Image for AI", systemImage: "photo.on.rectangle.angled") { pasteImage() }
                        Button("Smart Paste", systemImage: "clipboard") { pasteClipboard() }.keyboardShortcut("v", modifiers: .command)
                        Divider()
                        Button("Command Reference", systemImage: "book") { submit("help") }
                        Button("System Info", systemImage: "info.circle") { submit("sysinfo") }
                        Button("Clear Output", systemImage: "trash", role: .destructive) { shell.clearOutput() }
                            .keyboardShortcut("k", modifiers: .command)
                    }
                }
            }
            .alert("Terminal", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private var replBanner: some View {
        let isAgy = shell.replMode == .agy
        let tint = isAgy ? appearance.info : appearance.accent
        return HStack(spacing: 8) {
            Image(systemName: isAgy ? "sparkles" : "chevron.left.forwardslash.chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(isAgy ? "AGY (Gemini) Interactive" : "Codex (ChatGPT) Interactive")
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(appearance.text)
            Spacer()
            Button("/reset") { submit("/reset") }
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(appearance.text)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(appearance.panel, in: Capsule())
            Button("/exit") { submit("/exit") }
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(appearance.danger)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(appearance.danger.opacity(0.15), in: Capsule())
        }
        .padding(.horizontal, appearance.spacing)
        .padding(.vertical, 7)
        .background(tint.opacity(0.12))
        .overlay(alignment: .bottom) { Divider().overlay(tint.opacity(0.35)) }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: max(3, appearance.lineSpacing)) {
                    ForEach(shell.lines) { line in
                        let base = line.isError ? appearance.danger : line.isCommand ? appearance.accent : appearance.text
                        Text(CodePresentation.ansi(line.text, base: base))
                            .textSelection(.enabled)
                            .contextMenu {
                                Button(line.isCommand ? "Copy Command" : "Copy Output", systemImage: "doc.on.doc") {
                                    UIPasteboard.general.string = line.text
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !shell.streamingText.isEmpty {
                        Text(verbatim: shell.streamingText)
                            .foregroundStyle(appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if shell.isBusy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small).tint(appearance.accent)
                            Text("Running...")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                        .accessibilityLabel("Running command")
                    }
                    Color.clear.frame(height: 1).id("terminal-end")
                }
                .font(appearance.mono)
                .lineSpacing(appearance.lineSpacing)
                .padding(appearance.spacing)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: shell.lines.last?.id) { _, _ in proxy.scrollTo("terminal-end", anchor: .bottom) }
            .onChange(of: shell.streamingText) { _, _ in proxy.scrollTo("terminal-end", anchor: .bottom) }
        }
    }

    private var completionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(candidates, id: \.self) { value in
                    Button(value) {
                        input = value
                        candidates = []
                        focused = true
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(appearance.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(appearance.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(appearance.accent.opacity(0.35), lineWidth: 0.75))
                }
            }
            .padding(.horizontal, appearance.spacing)
            .padding(.vertical, 6)
        }
        .background(appearance.background)
    }

    private var extraKeys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                keyPill("↑", tint: appearance.text) { recall(-1) }
                    .accessibilityLabel("Previous command")
                keyPill("↓", tint: appearance.text) { recall(1) }
                    .accessibilityLabel("Next command")
                keyPill("TAB", tint: appearance.accent, action: complete)
                keyPill("CTRL+C", tint: container.terminalTask != nil ? appearance.danger : .secondary) {
                    container.terminalTask?.cancel()
                }
                ForEach(macros.keys) { key in
                    keyPill(key.label, tint: appearance.text) {
                        input += key.insertion
                        focused = true
                    }
                }
                keyPill("PASTE", tint: appearance.info) { pasteClipboard(); focused = true }
                keyPill("CLR", tint: .secondary) { shell.clearOutput() }
            }
            .padding(.horizontal, appearance.spacing)
            .padding(.vertical, 7)
        }
        .background(appearance.background)
    }

    private func keyPill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.monospaced().weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(appearance.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.22), lineWidth: 0.75))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !shell.attachments.isEmpty {
                Button {
                    shell.attachments.removeAll()
                } label: {
                    Label("\(shell.attachments.count) image(s) queued for AI · Tap to clear", systemImage: "photo.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(appearance.info)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(appearance.info.opacity(0.14), in: Capsule())
                }
            }
            Text(shell.promptPrefix)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(shell.replMode == .agy ? appearance.info : appearance.accent)
                .lineLimit(1)
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    pasteClipboard()
                    focused = true
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("Paste text or image")

                TextField(
                    shell.replMode == .shell ? "python3, pip, codex, agy, git..." : "Ask \(shell.replMode == .agy ? "AGY" : "Codex") or /exit...",
                    text: $input,
                    axis: .vertical
                )
                .font(appearance.mono)
                .lineLimit(1...6)
                .focused($focused)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onKeyPress(.tab) { complete(); return .handled }

                Button {
                    submit(input)
                } label: {
                    Image(systemName: "return")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(shell.replMode == .agy ? appearance.info : appearance.accent)
                .accessibilityLabel("Run command")
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || shell.isBusy)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .modifier(DeckSurface(appearance: appearance))
        .padding(.horizontal, appearance.spacing)
        .padding(.bottom, 10)
    }

    private func submit(_ command: String) {
        guard container.terminalTask == nil, !shell.isBusy else { return }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        input = ""
        candidates = []
        historyIndex = nil
        focused = true
        container.terminalTask = Task {
            defer { container.terminalTask = nil }
            await shell.runCommandLine(trimmed)
        }
    }

    private func recall(_ delta: Int) {
        guard !shell.history.isEmpty else { return }
        let next = min(shell.history.count, max(0, (historyIndex ?? shell.history.count) + delta))
        historyIndex = next
        input = next < shell.history.count ? shell.history[next] : ""
        focused = true
    }

    private func complete() {
        let choices = shell.completions(for: input)
        if choices.count == 1, let match = choices.first {
            input = match
            candidates = []
        } else {
            candidates = Array(choices.prefix(24))
        }
        focused = true
    }

    private func pasteText() {
        if let text = UIPasteboard.general.string { input += text }
    }

    private func pasteImage() {
        guard let image = UIPasteboard.general.image, shell.attachments.count < 4 else { return }
        do { shell.attachments.append(try container.workspace.saveImage(image)) }
        catch { message = error.localizedDescription }
    }

    private func pasteClipboard() {
        if UIPasteboard.general.hasImages { pasteImage() }
        else { pasteText() }
    }
}
