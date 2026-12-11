import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AgentConsoleView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var skills: SkillPackService
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    @EnvironmentObject private var authSession: AuthSessionService
    @AppStorage("approvalPolicy") private var approvalPolicy: ApprovalPolicy = .askOnDestructive
    @FocusState private var composerFocused: Bool

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var clearConfirmation = false
    @State private var showProviderSetup = false
    @State private var showDiagnostics = false
    @State private var runSession: UUID?
    @State private var status = ""
    @State private var stream = ""
    @State private var problem: String?
    @State private var hasCheckpoint = false
    @State private var continuousLoop = false

    private let appearance = DeckAppearance()

    private var agentAccent: Color { Color(hex: activeAgent.resolvedStyle.accentHex) }

    private var needsProviderAuth: Bool {
        let provider = activeProvider
        guard provider.kind != .appleFoundation else { return false }
        if provider.id == "ollama_lan" { return false }
        switch provider.resolvedAuthMode {
        case .remoteBridge:
            return (UserDefaults.standard.string(forKey: RemoteHostBridge.endpointPreference) ?? "").isEmpty
        case .oauthPKCE:
            return !authSession.hasOAuthToken(for: provider) && KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
        case .apiKey:
            return KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
        }
    }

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
        let model = activeAgent.modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? activeProvider.defaultModel : model
    }
    private var running: Bool { container.agentTask != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                composer
            }
            .background(Color(.systemBackground))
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
            .confirmationDialog("Xóa nội dung phiên chat này?", isPresented: $clearConfirmation, titleVisibility: .visible) {
                Button("Xóa phiên chat", role: .destructive) {
                    if let session { container.clearSession(session.id); refreshCheckpoint() }
                }
            }
            .alert("Thông báo", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("Đóng") { problem = nil }
            } message: { Text(problem ?? "") }
            .sheet(isPresented: $showProviderSetup) {
                ProviderEditSheet(
                    provider: activeProvider,
                    initialAPIKey: KeychainStore.shared.load(activeProvider.apiKeyKeychainID)
                ) { updated, newKey in
                    if updated.kind != .appleFoundation,
                       !KeychainStore.shared.save(newKey, for: updated.apiKeyKeychainID) { return false }
                    container.updateProvider(updated)
                    return true
                }
            }
            .sheet(isPresented: $showDiagnostics) {
                NavigationStack {
                    DiagnosticsCenterView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Xong") { showDiagnostics = false }
                            }
                        }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button("Phiên chat mới", systemImage: "square.and.pencil") { _ = container.createSession() }
                    .keyboardShortcut("n", modifiers: .command)
                Divider()
                ForEach(container.sessions) { item in
                    Button {
                        container.selectSession(item)
                    } label: {
                        if item.id == container.selectedSessionID {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
                Divider()
                Button("Xóa phiên hiện tại", systemImage: "trash", role: .destructive) { clearConfirmation = true }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(running)
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .accessibilityLabel("Lịch sử phiên chat")
        }

        ToolbarItem(placement: .principal) {
            Menu {
                Section("Chọn Trợ lý · \(activeModelLabel)") {
                    ForEach(container.agents) { agent in
                        Button {
                            switchAgent(agent)
                        } label: {
                            Label(agent.name, systemImage: agent.id == activeAgent.id ? "checkmark" : agent.icon)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: activeAgent.icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(agentAccent)
                    Text(activeAgent.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            }
            .disabled(running)
        }

        ToolbarItemGroup(placement: .topBarTrailing) {
            if running {
                Button {
                    container.agentTask?.cancel()
                } label: {
                    Label("Dừng", systemImage: "stop.circle.fill")
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("Dừng trợ lý")
            } else {
                Button {
                    _ = container.createSession()
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("Tạo phiên chat mới")
            }

            Menu {
                Picker("Chế độ duyệt AI", selection: $approvalPolicy) {
                    ForEach(ApprovalPolicy.allCases) { policy in
                        Text(policy.rawValue).tag(policy)
                    }
                }
                Toggle("Tự động lặp (Auto-loop)", isOn: $continuousLoop)
                Divider()
                Button {
                    showDiagnostics = true
                } label: {
                    Label(
                        diagnostics.errorCount > 0 ? "Chẩn đoán (\(diagnostics.errorCount) lỗi)" : "Chẩn đoán & Kỹ năng (\(activeAgent.resolvedSkillIDs.count))",
                        systemImage: diagnostics.errorCount > 0 ? "exclamationmark.triangle" : "checkmark.shield"
                    )
                }
                Button {
                    showProviderSetup = true
                } label: {
                    Label("Cấu hình \(activeProvider.name)", systemImage: "key.fill")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Tùy chọn trợ lý")
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if needsProviderAuth {
                        authSetupBanner
                    }
                    if session?.messages.isEmpty != false {
                        heroEmptyState
                    }
                    ForEach(session?.messages ?? []) { message in
                        MessageBubbleView(message: message, accentColor: agentAccent)
                    }
                    if running && runSession == session?.id {
                        streamingReplyView
                    }
                    Color.clear.frame(height: 1).id("agent-end")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: session?.messages.count) { _, _ in proxy.scrollTo("agent-end", anchor: .bottom) }
            .onChange(of: stream) { _, _ in proxy.scrollTo("agent-end", anchor: .bottom) }
        }
    }

    private var streamingReplyView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(agentAccent)
                Text(status.isEmpty ? "Đang suy luận..." : status)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            if !stream.isEmpty {
                DeckMarkdown(source: stream)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var authSetupBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(.orange)
                Text("Chưa kết nối \(activeProvider.name)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            Text("Hãy nhập API Key, đăng nhập tài khoản, bật PC Bridge hoặc chạy mô hình Apple trên máy để \(activeAgent.name) hoạt động.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Cấu hình ngay") { showProviderSetup = true }
                    .buttonStyle(.borderedProminent)
                    .tint(agentAccent)
                    .font(.caption.weight(.semibold))
                Button("Dùng Apple On-Device") {
                    var updated = activeAgent
                    updated.providerID = "apple_on_device"
                    container.upsertAgent(updated)
                }
                .buttonStyle(.bordered)
                .font(.caption.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var heroEmptyState: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Image(systemName: activeAgent.icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(agentAccent)
                    .frame(width: 58, height: 58)
                    .background(agentAccent.opacity(0.14), in: Circle())
                Text(activeAgent.name)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(activeAgent.role) · \(activeModelLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 12)

            HStack(spacing: 8) {
                ForEach(["codex", "agy"], id: \.self) { id in
                    if let target = container.agent(withID: id) {
                        let selected = activeAgent.id == id
                        let tint = Color(hex: target.resolvedStyle.accentHex)
                        Button {
                            switchAgent(target)
                        } label: {
                            Label(id == "codex" ? "Codex (ChatGPT)" : "AGY (Gemini)", systemImage: target.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(selected ? .white : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity)
                                .background(
                                    selected ? tint.opacity(0.85) : Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("GỢI Ý TÁC VỤ")
                    .font(.caption2.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                ForEach([
                    "Chạy run_self_test kiểm tra các tầng, đọc read_diagnostics và xuất báo cáo export_fix_report.",
                    "Viết script Python 3 thống kê các tệp trong Workspace, chạy kiểm thử và tóm tắt kết quả.",
                    "Tìm kiếm tài liệu trên web bằng web_search, mở trang đầu trong browser_control và tóm tắt.",
                    "Cài gói cowsay qua pip_install và kiểm tra chạy thử lệnh."
                ], id: \.self) { sample in
                    Button {
                        prompt = sample
                        send(resume: false)
                    } label: {
                        HStack(spacing: 10) {
                            Text(sample)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(running || hasCheckpoint)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasCheckpoint && !running {
                HStack(spacing: 10) {
                    Button {
                        send(resume: true)
                    } label: {
                        Label("Tiếp tục lượt bị gián đoạn", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(agentAccent)
                    Spacer()
                    Button("Bỏ qua", role: .destructive) { discardCheckpoint() }
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 16)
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
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.white, .black.opacity(0.75))
                                                .padding(3)
                                        }
                                } else {
                                    Label("Bỏ ảnh", systemImage: "xmark.circle")
                                }
                            }
                            .accessibilityLabel("Xóa ảnh đính kèm")
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: max(1, 4 - attachments.count), matching: .images) {
                        Label("Ảnh từ thư viện", systemImage: "photo.on.rectangle")
                    }.disabled(attachments.count >= 4)
                    Button("Chọn tệp", systemImage: "folder") { showFiles = true }
                    Divider()
                    Button("Dán ảnh", systemImage: "photo.on.rectangle.angled") { pasteImage() }
                    Button("Dán chữ", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { prompt += text }
                    }
                    Button("Dán thông minh", systemImage: "clipboard") {
                        if UIPasteboard.general.hasImages { pasteImage() }
                        else if let text = UIPasteboard.general.string { prompt += text }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel("Thêm tệp đính kèm")

                TextField("Nhắn cho \(activeAgent.name)...", text: $container.agentDraft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($composerFocused)
                    .padding(.vertical, 7)

                if running {
                    Button {
                        container.agentTask?.cancel()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Color.red, in: Circle())
                    }
                    .accessibilityLabel("Dừng phản hồi")
                } else {
                    Button {
                        send(resume: false)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(canSend ? agentAccent : Color(.tertiarySystemFill), in: Circle())
                    }
                    .disabled(!canSend)
                    .accessibilityLabel("Gửi tin nhắn")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .padding(.top, 6)
    }

    private var canSend: Bool {
        !running && !hasCheckpoint && (!prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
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
        guard !needsProviderAuth else {
            problem = "Chưa cấu hình \(activeProvider.name). Mở Hệ thống → \(activeProvider.name) để nhập API key hoặc đăng nhập tài khoản."
            return
        }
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
        status = "Đang kết nối..."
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
                    resume: false, onStream: { stream = $0 }, onStatus: { status = "Vòng \(cycle): \($0)" }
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
    let accentColor: Color
    @State private var copied = false

    init(message: ChatMessage, accentColor: Color = .accentColor) {
        self.message = message
        self.accentColor = accentColor
    }

    private var isUser: Bool { message.role == .user }

    var body: some View {
        if isUser {
            userMessageView
        } else {
            assistantMessageView
        }
    }

    private var userMessageView: some View {
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 8) {
                attachmentsView
                if !message.content.isEmpty {
                    Text(message.content)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contextMenu {
                            Button("Sao chép", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = message.content
                            }
                        }
                }
            }
        }
    }

    private var assistantMessageView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                Text("Trợ lý AI")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !message.content.isEmpty {
                    Button {
                        UIPasteboard.general.string = message.content
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(copied ? accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Sao chép phản hồi")
                }
            }

            attachmentsView

            if !message.content.isEmpty {
                DeckMarkdown(source: message.content)
            }

            ForEach(message.toolCalls) { call in
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        DiffText(text: call.diff ?? call.output)
                        Button("Chép kết quả", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = call.diff ?? call.output
                        }
                        .font(.caption)
                        .foregroundStyle(accentColor)
                    }
                    .padding(.top, 6)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: call.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(call.succeeded ? .green : .red)
                        Text(call.name)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(call.durationMs) ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var attachmentsView: some View {
        ForEach(message.attachments ?? []) { attachment in
            if let image = UIImage(contentsOfFile: container.workspace.imageURL(attachment).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Ảnh đính kèm")
            }
        }
    }
}
