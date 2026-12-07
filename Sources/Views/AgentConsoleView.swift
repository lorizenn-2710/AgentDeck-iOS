import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct AgentConsoleView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var skills: SkillPackService
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    @AppStorage("approvalPolicy") private var approvalPolicy: ApprovalPolicy = .askOnDestructive
    @FocusState private var composerFocused: Bool
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var clearConfirmation = false
    @State private var runSession: UUID?
    @State private var status = ""
    @State private var stream = ""
    @State private var problem: String?
    @State private var hasCheckpoint = false
    @State private var continuousLoop = false
    private let appearance = DeckAppearance()

    private var agentAccent: Color { Color(hex: activeAgent.resolvedStyle.accentHex) }

    private var prompt: String {
        get { container.agentDraft }
        nonmutating set { container.agentDraft = newValue }
    }

    private var attachments: [ImageAttachment] {
        get { container.agentDraftImages }
        nonmutating set { container.agentDraftImages = newValue }
    }

    private var session: ChatSession? { container.sessions.first { $0.id == container.selectedSessionID } }
    private var activeAgent: AgentProfile {
        session.flatMap { container.agent(withID: $0.agentID) } ?? container.activeAgent
    }
    private var activeProvider: ProviderConfig { container.provider(for: activeAgent) }
    private var activeModelLabel: String {
        let m = activeAgent.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? activeProvider.defaultModel : m
    }
    private var running: Bool { container.agentTask != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusRibbon
                transcript
                composer
            }
            .background(appearance.background)
            .foregroundStyle(appearance.text)
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .onAppear(perform: refreshCheckpoint)
            .onChange(of: container.selectedSessionID) { _, _ in refreshCheckpoint() }
            .onChange(of: photoItems) { _, selection in importPhotos(selection) }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
                    guard size <= 30_000_000 else { throw WorkspaceError.encodingFailed }
                    try addImage(Data(contentsOf: url))
                } catch { problem = error.localizedDescription }
            }
            .confirmationDialog("Clear this session?", isPresented: $clearConfirmation, titleVisibility: .visible) {
                Button("Clear Session", role: .destructive) {
                    if let session { container.clearSession(session.id); refreshCheckpoint() }
                }
            }
            .alert("Attachment", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: { Text(problem ?? "") }
        }
    }

    private var statusRibbon: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(container.agents) { agent in
                        Button {
                            switchAgent(agent)
                        } label: {
                            Label(agent.name, systemImage: agent.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: activeAgent.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(agentAccent)
                        Text(activeAgent.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.text)
                        Text("· \(activeModelLabel)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(appearance.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(agentAccent.opacity(0.45), lineWidth: 0.75))
                }
                .disabled(running)

                Menu {
                    ForEach(ApprovalPolicy.allCases) { policy in
                        Button(policy.rawValue) { approvalPolicy = policy }
                    }
                } label: {
                    Text(approvalPolicy == .fullAutonomous ? "FULL AUTO" : approvalPolicy == .auto ? "AUTO" : "GUARDED")
                        .font(.caption2.monospaced().bold())
                        .foregroundStyle(approvalPolicy == .fullAutonomous ? appearance.danger : agentAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(appearance.panel, in: Capsule())
                }

                Toggle("Loop", isOn: $continuousLoop)
                    .toggleStyle(.button)
                    .font(.caption2.monospaced().weight(.semibold))
                    .tint(agentAccent)

                NavigationLink { DiagnosticsCenterView() } label: {
                    Text(diagnostics.errorCount > 0 ? "\(diagnostics.errorCount) ERR" : "\(activeAgent.resolvedSkillIDs.count) skills")
                        .font(.caption2.monospaced())
                        .foregroundStyle(diagnostics.errorCount > 0 ? appearance.danger : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(appearance.panel, in: Capsule())
                }
            }
            .padding(.horizontal, appearance.spacing)
            .padding(.vertical, 8)
        }
        .overlay(alignment: .bottom) { Divider().overlay(appearance.border) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu("Sessions", systemImage: "clock.arrow.circlepath") {
                Button("New Session", systemImage: "plus") { _ = container.createSession() }
                    .keyboardShortcut("n", modifiers: .command)
                Divider()
                ForEach(container.sessions) { item in
                    Button(item.title) { container.selectSession(item) }
                }
                Divider()
                Button("Clear Session", systemImage: "trash", role: .destructive) { clearConfirmation = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(running)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if running {
                Button {
                    container.agentTask?.cancel()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.danger)
                }
                .accessibilityLabel("Stop agent")
            } else {
                Button("New", systemImage: "square.and.pencil") {
                    _ = container.createSession()
                }
                .accessibilityLabel("New session")
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: appearance.spacing) {
                    if session?.messages.isEmpty != false {
                        heroEmptyState
                    }
                    ForEach(session?.messages ?? []) { message in
                        MessageBubbleView(message: message)
                    }
                    if running && runSession == session?.id {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).tint(appearance.accent)
                                Text(status.isEmpty ? "Thinking..." : status)
                                    .font(.caption.monospaced().weight(.medium))
                                    .foregroundStyle(appearance.accent)
                            }
                            if !stream.isEmpty {
                                Text(verbatim: stream)
                                    .font(.body)
                                    .foregroundStyle(appearance.text)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(appearance.spacing)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(appearance.accent.opacity(0.3), lineWidth: 0.75))
                    }
                    Color.clear.frame(height: 1).id("agent-end")
                }
                .padding(appearance.spacing)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session?.messages.count) { _, _ in proxy.scrollTo("agent-end", anchor: .bottom) }
            .onChange(of: stream) { _, _ in proxy.scrollTo("agent-end", anchor: .bottom) }
        }
    }

    private var heroEmptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(activeAgent.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appearance.text)
                Text(activeAgent.role)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                ForEach(["codex", "agy"], id: \.self) { id in
                    if let target = container.agent(withID: id) {
                        let selected = activeAgent.id == id
                        let tint = id == "agy" ? appearance.info : appearance.accent
                        Button {
                            switchAgent(target)
                        } label: {
                            Label(id == "codex" ? "Codex (ChatGPT)" : "AGY (Gemini)", systemImage: target.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? .black : appearance.text)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(selected ? tint : appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? .clear : appearance.border, lineWidth: 0.75))
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("QUICK TASKS")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                ForEach([
                    "Run run_self_test, check read_diagnostics, and create a Fix Report with export_fix_report.",
                    "Write a Python 3 script stats.py to inspect workspace files, run it with run_python, and summarize output.",
                    "Search online docs with web_search, open the top URL in browser_control, and summarize findings.",
                    "Install pyyaml via pip_install and verify import yaml works in Python 3."
                ], id: \.self) { sample in
                    Button {
                        prompt = sample
                        send(resume: false)
                    } label: {
                        HStack(spacing: 10) {
                            Text(sample)
                                .font(.footnote)
                                .foregroundStyle(appearance.text)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
                    }
                    .disabled(running || hasCheckpoint)
                }
            }
        }
        .padding(.top, 8)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasCheckpoint && !running {
                HStack(spacing: 10) {
                    Button {
                        send(resume: true)
                    } label: {
                        Label("Resume Interrupted Turn", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accent)
                    Spacer()
                    Button("Discard", role: .destructive) { discardCheckpoint() }
                        .font(.caption.weight(.medium))
                }
            }
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { image in
                            Button {
                                attachments.removeAll { $0.id == image.id }
                                try? FileManager.default.removeItem(at: container.workspace.imageURL(image))
                            } label: {
                                if let preview = UIImage(contentsOfFile: container.workspace.imageURL(image).path) {
                                    Image(uiImage: preview)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.border, lineWidth: 0.75))
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.white, .black.opacity(0.75))
                                                .padding(3)
                                        }
                                } else {
                                    Label("Remove", systemImage: "xmark.circle")
                                }
                            }
                            .accessibilityLabel("Remove attachment")
                        }
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                Menu {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: max(1, 4 - attachments.count), matching: .images) {
                        Label("Photos", systemImage: "photo.on.rectangle")
                    }.disabled(attachments.count >= 4)
                    Button("Files", systemImage: "folder") { showFiles = true }
                    Divider()
                    Button("Paste Image", systemImage: "photo.on.rectangle.angled") { pasteImage() }
                    Button("Paste Text", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { prompt += text }
                    }
                    Button("Smart Paste", systemImage: "clipboard") {
                        if UIPasteboard.general.hasImages { pasteImage() }
                        else if let text = UIPasteboard.general.string { prompt += text }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(appearance.accent)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Add attachment")

                TextField("Ask \(activeAgent.name) or paste text/image...", text: $container.agentDraft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .padding(.vertical, 6)

                Button {
                    send(resume: false)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.bold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(activeAgent.id == "agy" ? appearance.info : appearance.accent)
                .accessibilityLabel("Send message")
                .disabled(running || hasCheckpoint || (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .modifier(DeckSurface(appearance: appearance))
        .padding(.horizontal, appearance.spacing)
        .padding(.bottom, 10)
    }

    private func switchAgent(_ agent: AgentProfile) {
        container.activateAgent(agent.id)
    }

    private func importPhotos(_ selection: [PhotosPickerItem]) {
        guard !selection.isEmpty else { return }
        Task {
            defer { photoItems = [] }
            do {
                for item in selection {
                    if let data = try await item.loadTransferable(type: Data.self) { try addImage(data) }
                }
            } catch { problem = error.localizedDescription }
        }
    }

    private func addImage(_ data: Data) throws {
        guard attachments.count < 4 else { return }
        attachments.append(try container.workspace.saveImageData(data))
    }

    private func pasteImage() {
        guard attachments.count < 4, let image = UIPasteboard.general.image else { return }
        do { attachments.append(try container.workspace.saveImage(image)) }
        catch { problem = error.localizedDescription }
    }

    private func refreshCheckpoint() {
        guard let session, let saved = container.workspace.loadJSON(
            AgentCheckpoint.self, fileName: container.checkpointFile(for: session.id)
        ) else { hasCheckpoint = false; return }
        hasCheckpoint = !container.hasCompletedTurn(user: saved.user.id, session: session.id)

    }

    private func discardCheckpoint() {
        guard let session else { return }
        if let saved = container.workspace.loadJSON(AgentCheckpoint.self, fileName: container.checkpointFile(for: session.id)) {
            container.discardPendingMessage(saved.user.id, in: session.id)
        }
        container.workspace.removeCheckpoint(named: container.checkpointFile(for: session.id))
        refreshCheckpoint()
    }

    private func send(resume: Bool) {
        guard !running, let session, !container.biometrics.isLocked else { return }
        guard resume || (!hasCheckpoint && (!prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty))
        else { return }
        composerFocused = false
        let agent = container.agent(withID: session.agentID) ?? container.activeAgent
        let provider = container.provider(for: agent)
        let file = container.checkpointFile(for: session.id)
        let message: ChatMessage
        if resume {
            guard let saved = container.workspace.loadJSON(AgentCheckpoint.self, fileName: file) else { return }
            message = saved.user
            guard !container.hasCompletedTurn(user: message.id, session: session.id) else { refreshCheckpoint(); return }
            if !session.messages.contains(where: { $0.id == message.id }) { container.appendMessage(message, to: session.id) }
        } else {
            var user = ChatMessage(role: .user, content: prompt.trimmingCharacters(in: .whitespacesAndNewlines))
            user.attachments = attachments
            message = user
            container.appendMessage(message, to: session.id)
            prompt = ""
            attachments = []
        }
        runSession = session.id
        stream = ""
        status = "Connecting..."
        let autoLoop = continuousLoop && !resume
        container.agentTask = Task {
            defer {
                container.agentTask = nil
                stream = ""
                refreshCheckpoint()
            }
            let firstResult = await container.agentRuntime.runTurn(
                agent: agent, provider: provider, history: session.messages, userPrompt: message.content,
                attachments: message.attachments ?? [], checkpointID: session.id.uuidString, userID: message.id,
                resume: resume, onStream: { stream = $0 }, onStatus: { status = $0 }
            )
            container.finishTurn(firstResult, user: message.id, session: session.id)

            var cycle = 1
            var lastComplete = firstResult.complete
            var lastOutput = firstResult.assistantMessage.content
            while autoLoop && lastComplete && cycle < 3 && !Task.isCancelled {
                let needsContinuation = lastOutput.localizedCaseInsensitiveContains("NEXT_CYCLE") ||
                    firstResult.toolRecords.contains(where: { !$0.succeeded })
                guard needsContinuation else { break }
                cycle += 1
                let followPrompt = "Autonomous Loop Cycle \(cycle)/3: inspect any errors via read_diagnostics or run_self_test and fix or verify remaining items."
                let followUser = ChatMessage(role: .user, content: followPrompt)
                container.appendMessage(followUser, to: session.id)
                let latestHistory = container.sessions.first(where: { $0.id == session.id })?.messages ?? session.messages
                let nextResult = await container.agentRuntime.runTurn(
                    agent: agent, provider: provider, history: latestHistory, userPrompt: followPrompt,
                    checkpointID: session.id.uuidString, userID: followUser.id,
                    resume: false, onStream: { stream = $0 }, onStatus: { status = "Loop \(cycle): \($0)" }
                )
                container.finishTurn(nextResult, user: followUser.id, session: session.id)
                lastComplete = nextResult.complete
                lastOutput = nextResult.assistantMessage.content
            }
        }
    }
}

struct MessageBubbleView: View {
    @EnvironmentObject private var container: AppContainer
    let message: ChatMessage
    @State private var copied = false
    private let appearance = DeckAppearance()
    init(message: ChatMessage) { self.message = message }

    private var isUser: Bool { message.role == .user }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(isUser ? "You" : "Agent", systemImage: isUser ? "person.crop.circle.fill" : "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isUser ? appearance.accent : appearance.info)
                Spacer()
                if !message.content.isEmpty {
                    Button {
                        UIPasteboard.general.string = message.content
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(copied ? appearance.accent : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy message")
                }
            }

            ForEach(message.attachments ?? []) { attachment in
                if let image = UIImage(contentsOfFile: container.workspace.imageURL(attachment).path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 230)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
                        .accessibilityLabel("Attached image")
                }
            }

            if !message.content.isEmpty {
                DeckMarkdown(source: message.content)
            }

            ForEach(message.toolCalls) { call in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        DiffText(text: call.diff ?? call.output)
                        Button("Copy Output", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = call.diff ?? call.output
                        }
                        .font(.caption)
                        .foregroundStyle(appearance.accent)
                    }
                    .padding(.top, 6)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: call.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(call.succeeded ? appearance.accent : appearance.danger)
                        Text(call.name)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(appearance.text)
                        Spacer()
                        Text("\(call.durationMs) ms")
                            .font(.caption2.monospaced())
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(appearance.background, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(appearance.border, lineWidth: 0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(appearance.spacing)
        .background(
            isUser ? appearance.accent.opacity(0.11) : appearance.panel,
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isUser ? appearance.accent.opacity(0.28) : appearance.border, lineWidth: 0.75)
        )
        .padding(isUser ? .leading : .trailing, isUser ? 28 : 0)
    }
}
