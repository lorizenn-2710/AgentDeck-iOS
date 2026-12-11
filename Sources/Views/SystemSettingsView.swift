import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SystemSettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var biometrics: BiometricLockService
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    @EnvironmentObject private var authSession: AuthSessionService
    private let appearance = DeckAppearance()
    @State private var editingProvider: ProviderConfig?
    @State private var apiKeyInput = ""
    @State private var githubPAT = ""
    @State private var githubFeedback = ""
    @AppStorage("approvalPolicy") private var approvalPolicy: ApprovalPolicy = .askOnDestructive

    var body: some View {
        NavigationStack {
            List {
                providersSection
                Section {
                    NavigationLink {
                        CapabilityMatrixView()
                    } label: {
                        Label("Trạng thái tính năng (chạy thật / cần Bridge)", systemImage: "checklist")
                    }
                }
                environmentSection
                securityAndPreferencesSection
                githubPatSection
            }
            .listStyle(.insetGrouped)
            .onAppear {
                githubPAT = KeychainStore.shared.load("provider.github.pat")
            }
            .navigationTitle("Hệ thống")
            .navigationBarTitleDisplayMode(.large)
            .sheet(item: $editingProvider) { provider in
                ProviderEditSheet(provider: provider, initialAPIKey: apiKeyInput) { updated, newKey in
                    if updated.kind != .appleFoundation {
                        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            guard KeychainStore.shared.save(trimmed, for: updated.apiKeyKeychainID) else { return false }
                        } else if updated.resolvedAuthMode == .apiKey {
                            // An empty field in API-key mode is an explicit clear.
                            _ = KeychainStore.shared.delete(updated.apiKeyKeychainID)
                        }
                        // OAuth sign-in writes its own token/key; an empty text
                        // field must not erase it on Save.
                    }
                    container.updateProvider(updated)
                    return true
                }
            }
        }
    }

    private var providersSection: some View {
        Section("Nhà cung cấp AI & CLI (Mã hóa Keychain)") {
            ForEach(container.providers) { provider in
                Button {
                    editingProvider = provider
                    apiKeyInput = KeychainStore.shared.load(provider.apiKeyKeychainID)
                } label: {
                    providerRow(provider)
                }
            }
        }
    }

    private func providerRow(_ provider: ProviderConfig) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("\(provider.defaultModel) · \(provider.kind.displayName)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if provider.kind == .appleFoundation {
                Text("TRÊN MÁY")
                    .font(.caption2.bold())
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.14), in: Capsule())
            } else {
                let hasKey = !KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
                let hasOAuth = authSession.hasOAuthToken(for: provider)
                let isBridge = provider.resolvedAuthMode == .remoteBridge
                let badgeText = isBridge ? "BRIDGE" : (hasOAuth && provider.resolvedAuthMode == .oauthPKCE ? "OAUTH" : (hasKey ? "ĐÃ CÀI KEY" : "CHƯA CÓ KEY"))
                let ready = isBridge || (provider.resolvedAuthMode == .oauthPKCE ? hasOAuth : hasKey)
                Text(badgeText)
                    .font(.caption2.bold())
                    .foregroundStyle(ready ? appearance.accent : .orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((ready ? appearance.accent : .orange).opacity(0.14), in: Capsule())
            }
        }
    }

    private var environmentSection: some View {
        Section("Môi trường & Thiết bị") {
            LabeledContent("Hệ điều hành", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
            LabeledContent("CPython Runtime", value: container.pythonRuntime.isCompiledIn ? "Đã nhúng (\(container.pythonRuntime.versionString.prefix(12)))" : "Thiếu framework")
            LabeledContent("Gói PyPI đã cài", value: "\(container.pythonRuntime.pipList().count) gói")
            LabeledContent("JavaScript Engine", value: "JavaScriptCore (ES6)")
            LabeledContent("Quyền Camera", value: authLabel(AVCaptureDevice.authorizationStatus(for: .video)))
            LabeledContent("Quyền Micro", value: authLabel(AVCaptureDevice.authorizationStatus(for: .audio)))
            LabeledContent("Bộ nhớ trống", value: String(format: "%.2f GB", Double(container.workspace.availableDiskBytes()) / 1_073_741_824.0))
        }
    }

    private var securityAndPreferencesSection: some View {
        Section("Quy trình & Bảo mật") {
            NavigationLink("Giao diện & Biểu tượng ứng dụng") { DeckAppearanceSettings() }
            NavigationLink("Phím tắt Terminal") { ExtraKeySettings() }
            NavigationLink("Máy chủ điều khiển từ xa (PC Bridge)") { RemoteBridgeSettings() }
            NavigationLink {
                DiagnosticsCenterView()
            } label: {
                HStack {
                    Text("Chẩn đoán & Tự kiểm tra")
                    Spacer()
                    if diagnostics.errorCount > 0 {
                        Text("\(diagnostics.errorCount) LỖI")
                            .font(.caption2.monospaced().bold())
                            .foregroundStyle(.red)
                    }
                }
            }
            Toggle("Khóa Face ID / Mật mã", isOn: Binding(
                get: { biometrics.isEnabled },
                set: { enabled in
                    if enabled { Task { await biometrics.enable() } }
                    else { biometrics.isEnabled = false }
                }
            ))
            if let error = biometrics.lastError, !biometrics.isEnabled {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Picker("Chế độ duyệt AI", selection: $approvalPolicy) {
                ForEach(ApprovalPolicy.allCases) { policy in Text(policy.rawValue).tag(policy) }
            }
        }
    }

    private var githubPatSection: some View {
        Section("Token GitHub tự cập nhật (Tùy chọn)") {
            SecureField("ghp_... (quyền repo + workflow để đẩy bản vá CI)", text: $githubPAT)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            HStack {
                Button("Lưu Token PAT") {
                    let ok = KeychainStore.shared.save(githubPAT, for: "provider.github.pat")
                    githubFeedback = ok ? "Đã lưu GitHub PAT vào Keychain." : "Không thể lưu Token."
                }
                if !githubFeedback.isEmpty {
                    Spacer()
                    Text(githubFeedback).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func authLabel(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Đã cấp quyền"
        case .denied: return "Từ chối"
        case .restricted: return "Bị hạn chế"
        case .notDetermined: return "Chưa yêu cầu"
        @unknown default: return "Không rõ"
        }
    }
}

struct ProviderEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authSession: AuthSessionService
    @State private var provider: ProviderConfig
    @State private var apiKey: String
    @State private var feedback: String?
    @State private var authMode: ProviderAuthMode
    @State private var oauthConfig: OAuthConfig
    @State private var remoteCmd: String
    @State private var probe: AuthConnectionProbe?
    @State private var showImporter = false
    @State private var googleSecret = ""

    let onSave: (ProviderConfig, String) -> Bool

    init(provider: ProviderConfig, initialAPIKey: String, onSave: @escaping (ProviderConfig, String) -> Bool) {
        _provider = State(initialValue: provider)
        _apiKey = State(initialValue: initialAPIKey)
        _authMode = State(initialValue: provider.resolvedAuthMode)
        let defaultOAuth: OAuthConfig = provider.id == "gemini" ? .googleGeminiPreset : .openAIPreset
        _oauthConfig = State(initialValue: provider.oauth ?? defaultOAuth)
        _remoteCmd = State(initialValue: provider.remoteCommandName ?? (provider.id == "gemini" ? "agy" : "codex"))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Điểm kết nối (Endpoint)") {
                    TextField("Tên nhà cung cấp", text: $provider.name)
                    if provider.kind != .appleFoundation {
                        TextField("URL máy chủ (Base URL)", text: $provider.baseURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("Mô hình mặc định", text: $provider.defaultModel)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } else {
                        Text("Chạy trực tiếp Apple FoundationModels trên thiết bị iOS 26/27 có bật Apple Intelligence.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if provider.kind != .appleFoundation {
                    Section("Phương thức xác thực") {
                        Picker("Chế độ", selection: $authMode) {
                            ForEach(ProviderAuthMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if authMode == .apiKey {
                        Section("API Key (Mã hóa Keychain)") {
                            SecureField(provider.kind == .geminiNative ? "AIza... (khóa Google AI Studio)" : "sk-... hoặc để trống cho Ollama LAN", text: $apiKey)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            Button("Mở trang lấy API Key bằng Safari", systemImage: "safari") {
                                Task { await authSession.openAPIKeyPortal(for: provider) }
                            }
                        }
                    } else if authMode == .oauthPKCE {
                        Section("Đăng nhập bằng tài khoản") {
                            if let preset = authSession.preset(for: provider) {
                                LabeledContent("Luồng", value: preset.displayName)
                                Text(provider.id == "openai"
                                     ? "Đăng nhập ChatGPT qua cửa sổ Safari trong app. AgentDeck đổi id_token thành API key dùng cho api.openai.com."
                                     : "Đăng nhập Google qua cửa sổ Safari trong app. AgentDeck nhận mã qua loopback 127.0.0.1; không cần nhập Client ID.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !preset.isConfigured {
                                    Label("Bản build này chưa nhúng client secret cho Google. Dùng API key AI Studio, hoặc lưu secret ở mục Nâng cao bên dưới.", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Button {
                                    signIn(preset: preset)
                                } label: {
                                    Label(
                                        authSession.isAuthenticating ? "Đang đăng nhập…" : "Đăng nhập \(preset.displayName)",
                                        systemImage: "person.badge.key.fill"
                                    )
                                }
                                .disabled(authSession.isAuthenticating || !preset.isConfigured)
                                if let status = authSession.lastStatus {
                                    Text(status)
                                        .font(.caption2)
                                        .foregroundStyle(authSession.lastError == nil ? Color.secondary : Color.red)
                                }
                                if authSession.hasOAuthToken(for: provider) {
                                    Button("Đăng xuất khỏi \(preset.displayName)", role: .destructive) {
                                        authSession.clearOAuthTokens(for: provider)
                                        apiKey = ""
                                        probe = nil
                                        feedback = "Đã đăng xuất và xóa token khỏi Keychain."
                                    }
                                }
                                Text("Nguồn OAuth: \(preset.source)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Nhà cung cấp này chưa có luồng đăng nhập dựng sẵn. Hãy dùng API Key hoặc nhập phiên từ PC.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Section("Nhập phiên đăng nhập từ máy tính") {
                            Button {
                                showImporter = true
                            } label: {
                                Label("Chọn auth.json / oauth_creds.json", systemImage: "doc.badge.arrow.up")
                            }
                            Text("~/.codex/auth.json hoặc ~/.gemini/oauth_creds.json. Tệp chỉ được đọc cục bộ, token lưu vào Keychain.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if provider.id == "gemini" {
                            Section("Nâng cao: Google OAuth client secret") {
                                SecureField("GOCSPX-… (chỉ lưu trong Keychain)", text: $googleSecret)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                Button("Lưu client secret vào Keychain") {
                                    let saved = KeychainStore.shared.save(
                                        googleSecret,
                                        for: "provider.gemini.oauth.clientSecret"
                                    )
                                    feedback = saved
                                        ? "Đã lưu client secret; nút đăng nhập Google sẽ dùng giá trị này."
                                        : "Không lưu được client secret."
                                }
                                Text("Chỉ cần khi bạn muốn dùng luồng đăng nhập Google công khai. Google bắt buộc client_secret cho OAuth client installed-app; dùng API key AI Studio nếu không có.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Section("Kiểm tra kết nối") {
                            Button {
                                testConnection()
                            } label: {
                                Label(probe == nil ? "Kiểm tra kết nối" : "Kiểm tra lại", systemImage: "antenna.radiowaves.left.and.right")
                            }
                            if let probe {
                                Text(probe.message)
                                    .font(.caption)
                                    .foregroundStyle(probe.succeeded ? .green : .red)
                                if !probe.models.isEmpty {
                                    Text(probe.models.prefix(6).joined(separator: " · "))
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Section("Cầu nối PC Bridge (Tài khoản Google / ChatGPT)") {
                            TextField("Tên lệnh CLI từ xa (vd: agy hoặc codex)", text: $remoteCmd)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            Text("Chuyển yêu cầu qua HTTPS tới scripts/remote_bridge.py trên máy Mac/Linux đã đăng nhập sẵn. Cấu hình URL và token trong Hệ thống → Máy chủ điều khiển từ xa.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { importCredentials(url) }
                case .failure(let error):
                    feedback = error.localizedDescription
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let feedback { Text(feedback).font(.footnote).foregroundStyle(.secondary).padding() }
            }
            .navigationTitle("Cấu hình \(provider.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        var copy = provider
                        copy.authMode = authMode
                        copy.oauth = oauthConfig
                        copy.remoteCommandName = remoteCmd
                        if onSave(copy, apiKey) { dismiss() }
                        else { feedback = "Keychain không thể lưu khóa này." }
                    }
                }
            }
        }
    }

    private func signIn(preset: OAuthPreset) {
        Task {
            var copy = provider
            copy.authMode = .oauthPKCE
            do {
                let tokens = try await authSession.signIn(provider: copy)
                if provider.id == "openai" {
                    // ChatGPT login yields an sk- API key; api.openai.com uses
                    // that key, not the OAuth access token.
                    authMode = .apiKey
                    apiKey = KeychainStore.shared.load(provider.apiKeyKeychainID)
                }
                var updated = provider
                updated.authMode = authMode
                updated.oauth = oauthConfig
                updated.remoteCommandName = remoteCmd
                _ = onSave(updated, apiKey)
                probe = AuthConnectionProbe(succeeded: true, message: "Đăng nhập xong.", models: [])
                feedback = tokens.apiKey == nil
                    ? "Đăng nhập \(preset.displayName) thành công."
                    : "Đăng nhập ChatGPT thành công; đã lưu API key vào Keychain."
            } catch {
                probe = nil
                feedback = error.localizedDescription
            }
        }
    }

    private func testConnection() {
        Task {
            var copy = provider
            copy.authMode = authMode
            probe = await authSession.testConnection(provider: copy)
        }
    }

    private func importCredentials(_ url: URL) {
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 1_000_000 else {
                feedback = "Tệp JSON vượt quá 1 MB."
                return
            }
            Task {
                do {
                    let message = try await authSession.importCredentialJSON(data, provider: provider)
                    if provider.id == "openai" {
                        authMode = .apiKey
                        apiKey = KeychainStore.shared.load(provider.apiKeyKeychainID)
                    }
                    feedback = message
                } catch {
                    feedback = error.localizedDescription
                }
            }
        } catch {
            feedback = error.localizedDescription
        }
    }
}

struct DeckAppearanceSettings: View {
    private let appearance = DeckAppearance()
    @State private var currentIcon = AppIconManager.currentOption()
    @State private var iconError: String?

    var body: some View {
        Form {
            Section("Biểu tượng ứng dụng (Icon)") {
                ForEach(AppIconOption.allCases) { option in
                    Button {
                        Task {
                            do {
                                try await AppIconManager.setIcon(option)
                                currentIcon = option
                                iconError = nil
                            } catch {
                                iconError = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            iconPreviewBadge(for: option)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(iconVietnameseName(for: option))
                                    .foregroundStyle(.primary)
                                Text(option.rawValue)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if currentIcon == option {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(appearance.accent)
                            }
                        }
                    }
                }
                if let iconError {
                    Text(iconError).font(.caption2).foregroundStyle(.red)
                }
            }

            Section("Bảng màu Terminal & Mã nguồn") {
                ForEach(DeckTheme.allCases) { item in
                    Button {
                        appearance.theme = item
                    } label: {
                        HStack(spacing: 12) {
                            HStack(spacing: 4) {
                                Circle().fill(item.colors.background).frame(width: 16, height: 16)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5))
                                Circle().fill(item.colors.panel).frame(width: 16, height: 16)
                                Circle().fill(item.colors.accent).frame(width: 16, height: 16)
                            }
                            Text(item.rawValue)
                                .foregroundStyle(.primary)
                            Spacer()
                            if appearance.theme == item {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(appearance.accent)
                            }
                        }
                    }
                }
                Picker("Màu nhấn giao diện", selection: appearance.$accentName) {
                    ForEach(["Theme", "Mint", "Blue", "Amber", "Rose"], id: \.self) { Text($0) }
                }
            }

            Section("Kiểu chữ (Typography)") {
                Picker("Phông chữ đơn cách", selection: appearance.$fontName) {
                    Text("SF Mono").tag("System")
                    Text("Menlo").tag("Menlo-Regular")
                    Text("Courier").tag("Courier")
                }
                Stepper("Cỡ chữ \(Int(appearance.fontSize)) pt", value: appearance.$fontSize, in: 11...18)
                Stepper("Giãn dòng \(Int(appearance.lineSpacing)) pt", value: appearance.$lineSpacing, in: 0...12)
            }

            Section("Bố cục & Xem trước Terminal") {
                Toggle("Khoảng cách gọn", isOn: appearance.$compact)
                Toggle("Hiệu ứng Liquid Glass (iOS 26/27)", isOn: appearance.$glass)
                VStack(alignment: .leading, spacing: 6) {
                    Text("u0_astrix@ios:~$ python3 -c \"print('ready')\"")
                        .font(appearance.mono)
                        .foregroundStyle(appearance.accent)
                    Text("ready")
                        .font(appearance.mono)
                        .foregroundStyle(appearance.text)
                }
                .lineSpacing(appearance.lineSpacing)
                .padding(appearance.spacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appearance.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.border, lineWidth: 0.75))
            }
        }
        .navigationTitle("Giao diện & Biểu tượng")
    }

    private func iconVietnameseName(for option: AppIconOption) -> String {
        switch option {
        case .primary: return "Ngọc lục bảo (Mặc định)"
        case .cyber: return "Cyber Neon"
        case .terminal: return "Terminal Đen"
        case .stealth: return "Ẩn mình (Matte Stealth)"
        }
    }

    private func iconPreviewBadge(for option: AppIconOption) -> some View {
        let gradient: [Color] = switch option {
        case .primary: [Color(hex: 0x10B981), Color(hex: 0x065F46)]
        case .cyber: [Color(hex: 0x6366F1), Color(hex: 0xEC4899)]
        case .terminal: [Color(hex: 0x1F2937), Color(hex: 0x030712)]
        case .stealth: [Color(hex: 0x334155), Color(hex: 0x0F172A)]
        }
        return Image(systemName: option.systemImageName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    }
}

struct ExtraKeySettings: View {
    private let storage = ExtraKeyStorage()

    private var keys: Binding<[ExtraKey]> {
        Binding(get: { storage.keys }, set: { storage.keys = $0 })
    }

    var body: some View {
        List {
            ForEach(keys) { $key in
                VStack(alignment: .leading) {
                    TextField("Tên phím", text: $key.label)
                    TextField("Nội dung chèn khi bấm", text: $key.insertion, axis: .vertical)
                        .font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
            .onMove { offsets, destination in
                var items = storage.keys
                items.move(fromOffsets: offsets, toOffset: destination)
                storage.keys = items
            }
            .onDelete { offsets in
                var items = storage.keys
                items.remove(atOffsets: offsets)
                storage.keys = items
            }
            Button("Thêm phím tắt", systemImage: "plus") {
                storage.keys += [ExtraKey(label: "PHÍM", insertion: "")]
            }
        }
        .navigationTitle("Phím tắt Terminal")
        .toolbar { EditButton() }
    }
}

struct RemoteBridgeSettings: View {
    @AppStorage(RemoteHostBridge.endpointPreference) private var endpoint = ""
    @State private var draftURL = ""
    @State private var token = ""
    @State private var feedback = ""

    var body: some View {
        Form {
            TextField("Địa chỉ HTTPS endpoint", text: $draftURL)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Bearer token xác thực", text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Lưu cấu hình") {
                let cleaned = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
                guard RemoteHostBridge.validEndpoint(cleaned) != nil else {
                    feedback = "Hãy nhập địa chỉ HTTPS hợp lệ."
                    return
                }
                guard !token.isEmpty, KeychainStore.shared.save(token, for: RemoteHostBridge.keychainAccount) else {
                    feedback = "Hãy nhập token có thể lưu vào Keychain."
                    return
                }
                endpoint = cleaned
                feedback = "Đã lưu. Dùng lệnh: remote <lệnh> [tham số] trong Terminal."
            }
            if !feedback.isEmpty { Text(feedback).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Máy chủ điều khiển từ xa")
        .onAppear { draftURL = endpoint; token = KeychainStore.shared.load(RemoteHostBridge.keychainAccount) }
    }
}
