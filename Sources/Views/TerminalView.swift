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
    private let appearance = DeckAppearance()
    private let macros = ExtraKeyStorage()
    private var latestOutput: String { shell.lines.last(where: { !$0.isCommand && !$0.text.isEmpty })?.text ?? "" }
    private var latestCommand: String { shell.lines.last(where: \.isCommand)?.text ?? "" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if shell.replMode != .shell {
                    replBanner
                }
                terminalSurface
                if !candidates.isEmpty {
                    completionStrip
                }
                Divider().overlay(appearance.border)
                accessoryBar
            }
            .background(appearance.background)
            .foregroundStyle(appearance.text)
            .navigationTitle(shell.currentDir.isEmpty ? "Terminal (~)" : "Terminal (~/\(shell.currentDir))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { terminalToolbar }
            .onAppear { focused = true }
            .alert("Terminal", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("Đóng") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    @ToolbarContentBuilder
    private var terminalToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if container.terminalTask != nil {
                Button {
                    container.terminalTask?.cancel()
                } label: {
                    Label("Dừng", systemImage: "stop.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.danger)
                }
            }
            Menu {
                Button("Sao chép lệnh cuối", systemImage: "terminal") { UIPasteboard.general.string = latestCommand }
                Button("Sao chép kết quả cuối", systemImage: "doc.on.doc") { UIPasteboard.general.string = latestOutput }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Sao chép toàn bộ màn hình", systemImage: "doc.on.doc.fill") {
                    UIPasteboard.general.string = shell.lines.map(\.text).joined(separator: "\n")
                }
                Divider()
                Button("Dán chữ vào dòng lệnh", systemImage: "doc.on.clipboard") { pasteText(); focused = true }
                Button("Đính kèm ảnh cho AI", systemImage: "photo.on.rectangle.angled") { pasteImage() }
                Divider()
                Button("Chạy hello.py mẫu", systemImage: "play.fill") { submit("python3 hello.py") }
                Button("Hướng dẫn lệnh (help)", systemImage: "book") { submit("help") }
                Button("Thông tin thiết bị (sysinfo)", systemImage: "info.circle") { submit("sysinfo") }
                Divider()
                Button("Xóa màn hình", systemImage: "trash", role: .destructive) { shell.clearOutput() }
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

    private var terminalSurface: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: max(2, appearance.lineSpacing)) {
                    ForEach(shell.lines) { line in
                        if line.isCommand {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("❯")
                                    .foregroundStyle(appearance.accent)
                                Text(line.text)
                                    .foregroundStyle(appearance.text.opacity(0.95))
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            let base = line.isError ? appearance.danger : appearance.text.opacity(0.88)
                            Text(CodePresentation.ansi(line.text, base: base))
                                .textSelection(.enabled)
                                .contextMenu {
                                    Button("Sao chép", systemImage: "doc.on.doc") {
                                        UIPasteboard.general.string = line.text
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if !shell.streamingText.isEmpty {
                        Text(verbatim: shell.streamingText)
                            .foregroundStyle(appearance.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if shell.isBusy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini).tint(appearance.accent)
                            Text("Đang thực thi... (nhấn ^C để ngắt)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    } else {
                        inlinePromptRow
                    }

                    Color.clear.frame(height: 1).id("terminal-end")
                }
                .font(appearance.mono)
                .lineSpacing(appearance.lineSpacing)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: shell.lines.count) { _, _ in
                proxy.scrollTo("terminal-end", anchor: .bottom)
            }
            .onChange(of: shell.streamingText) { _, _ in
                proxy.scrollTo("terminal-end", anchor: .bottom)
            }
            .onChange(of: shell.isBusy) { _, _ in
                proxy.scrollTo("terminal-end", anchor: .bottom)
            }
        }
    }

    private var inlinePromptRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !shell.attachments.isEmpty {
                Button {
                    shell.attachments.removeAll()
                } label: {
                    Label("\(shell.attachments.count) ảnh đính kèm cho AI · Chạm để bỏ", systemImage: "photo.fill")
                        .font(.caption2)
                        .foregroundStyle(appearance.info)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(shell.promptPrefix)
                    .foregroundStyle(shell.replMode == .agy ? appearance.info : appearance.accent)
                    .fontWeight(.semibold)
                    .fixedSize()
                TextField("nhập lệnh...", text: $input)
                    .font(appearance.mono)
                    .foregroundStyle(appearance.text)
                    .tint(appearance.accent)
                    .focused($focused)
                    .submitLabel(.return)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { submit(input) }
                    .onKeyPress(.tab) { complete(); return .handled }
                    .onKeyPress(.upArrow) { recall(-1); return .handled }
                    .onKeyPress(.downArrow) { recall(1); return .handled }
            }
        }
        .padding(.top, 4)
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
                keyPill("TAB", tint: appearance.accent, action: complete)
                keyPill("^C", tint: container.terminalTask != nil ? appearance.danger : .secondary) {
                    container.terminalTask?.cancel()
                }
                keyPill("↑", tint: appearance.text) { recall(-1) }
                keyPill("↓", tint: appearance.text) { recall(1) }
                ForEach(["|", ">", "/", "-", "~"], id: \.self) { sym in
                    keyPill(sym, tint: appearance.text) {
                        input += sym
                        focused = true
                    }
                }
                ForEach(macros.keys) { key in
                    keyPill(key.label, tint: appearance.info) {
                        input += key.insertion
                        focused = true
                    }
                }
                keyPill("DÁN", tint: appearance.info) { pasteClipboard(); focused = true }
                keyPill("XÓA", tint: .secondary) { shell.clearOutput() }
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
        guard !trimmed.isEmpty else {
            focused = true
            return
        }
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
