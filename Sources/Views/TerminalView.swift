import SwiftTerm
import SwiftUI
import UIKit

struct TerminalView: View {
    @EnvironmentObject private var shell: TermuxShellEngine
    @EnvironmentObject private var container: AppContainer

    @State private var candidates: [String] = []
    @State private var message: String?
    @State private var bridge = TerminalBridge()

    private let appearance = DeckAppearance()
    private let macros = ExtraKeyStorage()

    private var latestOutput: String { shell.lines.last(where: { !$0.isCommand && !$0.text.isEmpty })?.text ?? "" }
    private var latestCommand: String { shell.lines.last(where: \.isCommand)?.text ?? "" }
    private var navTitle: String { shell.currentDir.isEmpty ? "Terminal (~)" : "Terminal (~/\(shell.currentDir))" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if shell.replMode != .shell {
                    replBanner
                }
                terminalCanvas
                if !candidates.isEmpty {
                    completionStrip
                }
                Divider().overlay(appearance.border)
                accessoryBar
            }
            .background(appearance.background)
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { terminalToolbar }
            .alert("Terminal", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("Đóng") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private var terminalCanvas: some View {
        SwiftTermContainer(
            shell: shell,
            isTaskRunning: container.terminalTask != nil,
            appearance: appearance,
            bridge: bridge,
            onSubmit: { cmd in submit(cmd) },
            onInterrupt: { cancelActiveTask() },
            onComplete: { current in handleCompletion(for: current) },
            onClear: { shell.clearOutput() }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.background)
    }

    @ToolbarContentBuilder
    private var terminalToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if container.terminalTask != nil {
                Button {
                    cancelActiveTask()
                } label: {
                    Label("Dừng", systemImage: "stop.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.danger)
                }
            }
            Menu {
                Button("Sao chép lệnh cuối", systemImage: "terminal") {
                    UIPasteboard.general.string = latestCommand
                }
                Button("Sao chép kết quả cuối", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = latestOutput
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Sao chép toàn bộ màn hình", systemImage: "doc.on.doc.fill") {
                    UIPasteboard.general.string = shell.lines.map(\.text).joined(separator: "\n")
                }
                Divider()
                Button("Dán chữ vào dòng lệnh", systemImage: "doc.on.clipboard") { pasteText() }
                Button("Đính kèm ảnh cho AI", systemImage: "photo.on.rectangle.angled") { pasteImage() }
                if !shell.attachments.isEmpty {
                    Button("Bỏ \(shell.attachments.count) ảnh đính kèm", systemImage: "xmark.circle") {
                        shell.attachments.removeAll()
                    }
                }
                Divider()
                Button("Chạy hello.py mẫu", systemImage: "play.fill") { submit("python3 hello.py") }
                Button("Hướng dẫn lệnh (help)", systemImage: "book") { submit("help") }
                Button("Thông tin thiết bị (sysinfo)", systemImage: "info.circle") { submit("sysinfo") }
                Divider()
                Button("Xóa màn hình", systemImage: "trash", role: .destructive) {
                    bridge.coordinator?.clearTerminal()
                }
                .keyboardShortcut("k", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(appearance.accent)
            }
        }
    }

    private var replBanner: some View {
        let isAgy = shell.replMode == .agy
        let tint = isAgy ? appearance.info : appearance.accent
        return HStack(spacing: 8) {
            Image(systemName: isAgy ? "sparkles" : "chevron.left.forwardslash.chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(isAgy ? "Chế độ AGY (Gemini)" : "Chế độ Codex (ChatGPT)")
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(appearance.text)
            Spacer()
            Button("/reset") { submit("/reset") }
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(appearance.panel, in: Capsule())
            Button("/exit") { submit("/exit") }
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(appearance.danger)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(appearance.danger.opacity(0.15), in: Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12))
        .overlay(alignment: .bottom) { Divider().overlay(tint.opacity(0.35)) }
    }

    private var completionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(candidates, id: \.self) { value in
                    Button(value) {
                        bridge.coordinator?.replaceBuffer(with: value)
                        candidates = []
                    }
                    .font(.caption2.monospaced())
                    .foregroundStyle(appearance.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(appearance.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(appearance.accent.opacity(0.35), lineWidth: 0.75))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .background(appearance.background)
    }

    private var accessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                keyPill("TAB", tint: appearance.accent) {
                    bridge.coordinator?.triggerCompletion()
                }
                keyPill("^C", tint: container.terminalTask != nil ? appearance.danger : .secondary) {
                    cancelActiveTask()
                }
                keyPill("↑", tint: appearance.text) {
                    bridge.coordinator?.recallHistory(-1)
                }
                keyPill("↓", tint: appearance.text) {
                    bridge.coordinator?.recallHistory(1)
                }
                ForEach(["|", ">", "/", "-", "~"], id: \.self) { sym in
                    keyPill(sym, tint: appearance.text) {
                        bridge.coordinator?.insertExternalText(sym)
                    }
                }
                ForEach(macros.keys) { key in
                    keyPill(key.label, tint: appearance.info) {
                        bridge.coordinator?.insertExternalText(key.insertion)
                    }
                }
                keyPill("DÁN", tint: appearance.info) { pasteClipboard() }
                keyPill("XÓA", tint: .secondary) { bridge.coordinator?.clearTerminal() }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .background(appearance.panel)
    }

    private func keyPill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(appearance.surfaceRaised, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tint.opacity(0.22), lineWidth: 0.5))
    }

    private func submit(_ command: String) {
        guard container.terminalTask == nil, !shell.isBusy else { return }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        candidates = []
        guard !trimmed.isEmpty else {
            bridge.coordinator?.renderPromptIfNeeded(force: true)
            return
        }
        container.terminalTask = Task {
            defer { container.terminalTask = nil }
            await shell.runCommandLine(trimmed)
        }
    }

    private func cancelActiveTask() {
        container.terminalTask?.cancel()
        bridge.coordinator?.handleInterruptFeedback()
    }

    private func handleCompletion(for current: String) {
        let choices = shell.completions(for: current)
        if choices.count == 1, let match = choices.first {
            bridge.coordinator?.replaceBuffer(with: match)
            candidates = []
        } else {
            candidates = Array(choices.prefix(24))
        }
    }

    private func pasteText() {
        if let text = UIPasteboard.general.string {
            bridge.coordinator?.insertExternalText(text)
        }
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

@MainActor
private final class TerminalBridge {
    weak var coordinator: SwiftTermContainer.Coordinator?
}

private struct SwiftTermContainer: UIViewRepresentable {
    @ObservedObject var shell: TermuxShellEngine
    let isTaskRunning: Bool
    let appearance: DeckAppearance
    let bridge: TerminalBridge
    let onSubmit: (String) -> Void
    let onInterrupt: () -> Void
    let onComplete: (String) -> Void
    let onClear: () -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(
            shell: shell,
            onSubmit: onSubmit,
            onInterrupt: onInterrupt,
            onComplete: onComplete,
            onClear: onClear
        )
        bridge.coordinator = coordinator
        return coordinator
    }

    func makeUIView(context: Context) -> SwiftTermHostView {
        let font = resolveFont(appearance: appearance)
        let view = SwiftTermHostView(frame: .zero, font: font)
        view.inputAccessoryView = nil
        view.terminalDelegate = context.coordinator
        applyTheme(to: view)
        context.coordinator.attach(view)
        DispatchQueue.main.async {
            _ = view.becomeFirstResponder()
            context.coordinator.syncFromShell(isBusy: shell.isBusy || isTaskRunning)
        }
        return view
    }

    func updateUIView(_ uiView: SwiftTermHostView, context: Context) {
        bridge.coordinator = context.coordinator
        context.coordinator.updateCallbacks(
            shell: shell,
            onSubmit: onSubmit,
            onInterrupt: onInterrupt,
            onComplete: onComplete,
            onClear: onClear
        )
        applyTheme(to: uiView)
        let targetFont = resolveFont(appearance: appearance)
        if uiView.font.fontName != targetFont.fontName || abs(uiView.font.pointSize - targetFont.pointSize) > 0.25 {
            uiView.font = targetFont
        }
        uiView.updateSizeIfNeeded()
        context.coordinator.syncFromShell(isBusy: shell.isBusy || isTaskRunning)
    }

    static func dismantleUIView(_ uiView: SwiftTermHostView, coordinator: Coordinator) {
        closeWhenMetalIsIdle(uiView)
    }

    @MainActor
    private static func closeWhenMetalIsIdle(_ view: SwiftTermHostView) {
        guard !view.updateUiClosed() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { @MainActor in
            closeWhenMetalIsIdle(view)
        }
    }

    private func resolveFont(appearance: DeckAppearance) -> UIFont {
        let size = appearance.pointSize
        if appearance.fontName != "System", let custom = UIFont(name: appearance.fontName, size: size) {
            return custom
        }
        return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func applyTheme(to view: SwiftTermHostView) {
        view.nativeBackgroundColor = UIColor(appearance.background)
        view.nativeForegroundColor = UIColor(appearance.text)
        view.caretColor = UIColor(appearance.accent)
        view.backgroundColor = UIColor(appearance.background)
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        private weak var terminalView: SwiftTermHostView?
        private var shell: TermuxShellEngine
        private var onSubmit: (String) -> Void
        private var onInterrupt: () -> Void
        private var onComplete: (String) -> Void
        private var onClear: () -> Void

        private var renderedLineIDs: [UUID] = []
        private var lastStreaming = ""
        private var lastNonEmptyStream = ""
        private var streamHadContent = false
        private var lineBuffer = ""
        private var historyIndex: Int?
        private var promptVisible = false
        private var lastPromptPrefix = ""

        init(
            shell: TermuxShellEngine,
            onSubmit: @escaping (String) -> Void,
            onInterrupt: @escaping () -> Void,
            onComplete: @escaping (String) -> Void,
            onClear: @escaping () -> Void
        ) {
            self.shell = shell
            self.onSubmit = onSubmit
            self.onInterrupt = onInterrupt
            self.onComplete = onComplete
            self.onClear = onClear
        }

        func attach(_ view: SwiftTermHostView) {
            terminalView = view
        }

        func updateCallbacks(
            shell: TermuxShellEngine,
            onSubmit: @escaping (String) -> Void,
            onInterrupt: @escaping () -> Void,
            onComplete: @escaping (String) -> Void,
            onClear: @escaping () -> Void
        ) {
            self.shell = shell
            self.onSubmit = onSubmit
            self.onInterrupt = onInterrupt
            self.onComplete = onComplete
            self.onClear = onClear
        }

        func syncFromShell(isBusy: Bool) {
            guard let terminal = terminalView else { return }
            let lines = shell.lines

            if lines.count < renderedLineIDs.count || (!renderedLineIDs.isEmpty && lines.first?.id != renderedLineIDs.first) {
                terminal.feed(text: "\u{1B}[2J\u{1B}[H")
                renderedLineIDs = []
                lastStreaming = ""
                lastNonEmptyStream = ""
                streamHadContent = false
                promptVisible = false
            }

            if lines.count > renderedLineIDs.count {
                if promptVisible {
                    terminal.feed(text: "\r\u{1B}[K")
                    promptVisible = false
                }
                for line in lines[renderedLineIDs.count...] {
                    if line.isCommand {
                        streamHadContent = false
                        lastNonEmptyStream = ""
                        terminal.feed(text: "\u{1B}[1;36m\(shell.promptPrefix)\u{1B}[0m\(line.text)\r\n")
                    } else {
                        if streamHadContent {
                            let trimmedLine = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedStream = lastNonEmptyStream.trimmingCharacters(in: .whitespacesAndNewlines)
                            streamHadContent = false
                            lastNonEmptyStream = ""
                            if !trimmedStream.isEmpty && trimmedLine == trimmedStream {
                                terminal.feed(text: "\r\n")
                                continue
                            }
                            if !trimmedStream.isEmpty && trimmedLine.hasPrefix(trimmedStream) {
                                let remainder = String(trimmedLine.dropFirst(trimmedStream.count))
                                if !remainder.isEmpty {
                                    terminal.feed(text: normalizeLineEndings(remainder))
                                }
                                terminal.feed(text: "\r\n")
                                continue
                            }
                            terminal.feed(text: "\r\n")
                        }
                        if line.text.isEmpty {
                            terminal.feed(text: "\r\n")
                        } else if line.isError {
                            let formatted = normalizeLineEndings(line.text)
                            terminal.feed(text: "\u{1B}[31m\(formatted)\u{1B}[0m\r\n")
                        } else {
                            terminal.feed(text: normalizeLineEndings(line.text) + "\r\n")
                        }
                    }
                }
                renderedLineIDs = lines.map(\.id)
            }

            let stream = shell.streamingText
            if stream != lastStreaming {
                if !stream.isEmpty {
                    if promptVisible {
                        terminal.feed(text: "\r\u{1B}[K")
                        promptVisible = false
                    }
                    if stream.hasPrefix(lastStreaming) {
                        let delta = String(stream.dropFirst(lastStreaming.count))
                        terminal.feed(text: normalizeLineEndings(delta))
                    } else {
                        if !lastStreaming.isEmpty { terminal.feed(text: "\r\n") }
                        terminal.feed(text: normalizeLineEndings(stream))
                    }
                    streamHadContent = true
                    lastNonEmptyStream = stream
                }
                lastStreaming = stream
            }

            if !isBusy && !promptVisible {
                renderPrompt()
            } else if !isBusy && promptVisible && lastPromptPrefix != shell.promptPrefix {
                redrawCurrentInputLine()
            }
        }

        func clearTerminal() {
            lineBuffer = ""
            historyIndex = nil
            lastStreaming = ""
            lastNonEmptyStream = ""
            streamHadContent = false
            promptVisible = false
            renderedLineIDs = []
            onClear()
            terminalView?.feed(text: "\u{1B}[2J\u{1B}[H")
            renderPromptIfNeeded(force: true)
            _ = terminalView?.becomeFirstResponder()
        }

        func renderPromptIfNeeded(force: Bool = false) {
            if force { promptVisible = false }
            guard !shell.isBusy, !promptVisible else { return }
            renderPrompt()
        }

        func insertExternalText(_ text: String) {
            guard !shell.isBusy, let terminal = terminalView else { return }
            let sanitized = text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            guard !sanitized.isEmpty else { return }
            if !promptVisible { renderPrompt() }
            lineBuffer += sanitized
            terminal.feed(text: sanitized)
            _ = terminal.becomeFirstResponder()
        }

        func replaceBuffer(with value: String) {
            guard !shell.isBusy else { return }
            lineBuffer = value
            redrawCurrentInputLine()
            _ = terminalView?.becomeFirstResponder()
        }

        func triggerCompletion() {
            guard !shell.isBusy else { return }
            onComplete(lineBuffer)
        }

        func recallHistory(_ delta: Int) {
            guard !shell.isBusy, !shell.history.isEmpty else { return }
            let next = min(shell.history.count, max(0, (historyIndex ?? shell.history.count) + delta))
            historyIndex = next
            lineBuffer = next < shell.history.count ? shell.history[next] : ""
            redrawCurrentInputLine()
            _ = terminalView?.becomeFirstResponder()
        }

        func handleInterruptFeedback() {
            lineBuffer = ""
            historyIndex = nil
            if promptVisible {
                terminalView?.feed(text: "^C\r\n")
                promptVisible = false
            }
        }

        private func renderPrompt() {
            guard let terminal = terminalView else { return }
            let color = shell.replMode == .agy ? "\u{1B}[1;34m" : "\u{1B}[1;36m"
            lastPromptPrefix = shell.promptPrefix
            terminal.feed(text: "\(color)\(shell.promptPrefix)\u{1B}[0m\(lineBuffer)")
            promptVisible = true
        }

        private func redrawCurrentInputLine() {
            guard let terminal = terminalView else { return }
            let color = shell.replMode == .agy ? "\u{1B}[1;34m" : "\u{1B}[1;36m"
            lastPromptPrefix = shell.promptPrefix
            terminal.feed(text: "\r\u{1B}[K\(color)\(shell.promptPrefix)\u{1B}[0m\(lineBuffer)")
            promptVisible = true
        }

        private func normalizeLineEndings(_ input: String) -> String {
            input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        }

        // MARK: - TerminalViewDelegate

        func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
            let bytes = Array(data)
            if bytes == [0x03] {
                onInterrupt()
                return
            }
            if bytes == [0x04], lineBuffer.isEmpty, shell.replMode != .shell {
                terminalView?.feed(text: "\r\n")
                promptVisible = false
                onSubmit("/exit")
                return
            }
            if bytes == [0x0c] {
                clearTerminal()
                return
            }
            guard !shell.isBusy else { return }

            if bytes == [0x1b, 0x5b, 0x41] {
                recallHistory(-1)
                return
            }
            if bytes == [0x1b, 0x5b, 0x42] {
                recallHistory(1)
                return
            }
            if bytes == [0x15] {
                lineBuffer = ""
                redrawCurrentInputLine()
                return
            }
            if bytes == [0x09] {
                triggerCompletion()
                return
            }

            if bytes == [0x7f] || bytes == [0x08] {
                if !lineBuffer.isEmpty {
                    let removed = lineBuffer.removeLast()
                    if removed.isASCII {
                        source.feed(text: "\u{08} \u{08}")
                    } else {
                        redrawCurrentInputLine()
                    }
                }
                return
            }

            if bytes == [0x0d] || bytes == [0x0a] {
                let cmd = lineBuffer
                lineBuffer = ""
                historyIndex = nil
                promptVisible = false
                if cmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    source.feed(text: "\r\n")
                } else {
                    source.feed(text: "\r\u{1B}[K")
                }
                onSubmit(cmd)
                return
            }

            guard let incoming = String(bytes: bytes, encoding: .utf8), !incoming.isEmpty else { return }
            let filtered = String(incoming.filter { $0 == " " || !($0.asciiValue.map { $0 < 0x20 || $0 == 0x7f } ?? false) })
            guard !filtered.isEmpty else { return }

            if filtered.contains("\r") || filtered.contains("\n") {
                let parts = filtered.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
                if let first = parts.first, !first.isEmpty {
                    let chunk = String(first)
                    lineBuffer += chunk
                    source.feed(text: chunk)
                }
                if parts.count > 1 {
                    let cmd = lineBuffer
                    lineBuffer = ""
                    historyIndex = nil
                    promptVisible = false
                    source.feed(text: "\r\u{1B}[K")
                    onSubmit(cmd)
                }
                return
            }

            if !promptVisible { renderPrompt() }
            lineBuffer += filtered
            source.feed(text: filtered)
        }

        func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}
        func scrolled(source: SwiftTerm.TerminalView, position: Double) {}
        func requestOpenLink(source: SwiftTerm.TerminalView, request: TerminalLinkRequest) {}
        func bell(source: SwiftTerm.TerminalView) {}
        func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
            if let text = String(data: content, encoding: .utf8) {
                UIPasteboard.general.string = text
            }
        }
        func clipboardRead(source: SwiftTerm.TerminalView) -> Data? {
            UIPasteboard.general.string?.data(using: .utf8)
        }
        func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
    }
}

private final class SwiftTermHostView: SwiftTerm.TerminalView {
    private var lastAppliedSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        updateSizeIfNeeded()
    }

    func updateSizeIfNeeded() {
        let newSize = bounds.size
        guard newSize.width.isFinite, newSize.width > 0,
              newSize.height.isFinite, newSize.height > 0 else {
            return
        }
        if newSize != lastAppliedSize {
            lastAppliedSize = newSize
            processSizeChange(newSize: newSize)
        }
    }
}
