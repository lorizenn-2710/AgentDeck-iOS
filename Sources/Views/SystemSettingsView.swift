import SwiftUI
import AVFoundation
import UIKit

struct SystemSettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var biometrics: BiometricLockService
    private var appearance = DeckAppearance()
    @State private var editingProvider: ProviderConfig?
    @State private var apiKeyInput = ""
    @AppStorage("approvalPolicy") private var approvalPolicy: ApprovalPolicy = .askOnDestructive

    var body: some View {
        NavigationStack {
            List {
                Section("AI Providers & CLIs (Keychain Encrypted)") {
                    ForEach(container.providers) { provider in
                        Button {
                            editingProvider = provider
                            apiKeyInput = KeychainStore.shared.load(provider.apiKeyKeychainID)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(provider.name)
                                        .font(.headline)
                                        .foregroundStyle(appearance.text)
                                    Text("\(provider.defaultModel) · \(provider.kind.displayName)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if provider.kind == .appleFoundation {
                                    Text("ON-DEVICE")
                                        .font(.caption2.bold())
                                        .foregroundStyle(appearance.info)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(appearance.info.opacity(0.14), in: Capsule())
                                } else {
                                    let hasKey = !KeychainStore.shared.load(provider.apiKeyKeychainID).isEmpty
                                    Text(hasKey ? "KEY SET" : "NO KEY")
                                        .font(.caption2.bold())
                                        .foregroundStyle(hasKey ? appearance.accent : appearance.warning)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background((hasKey ? appearance.accent : appearance.warning).opacity(0.14), in: Capsule())
                                }
                            }
                        }
                        .listRowBackground(appearance.panel)
                    }
                }

                Section("Embedded Runtimes & Device") {
                    LabeledContent("OS", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    LabeledContent("CPython Runtime", value: container.pythonRuntime.isCompiledIn ? "Embedded (\(container.pythonRuntime.versionString.prefix(12)))" : "Requires CI / fetch_python_ios.sh")
                    LabeledContent("PyPI Packages", value: "\(container.pythonRuntime.pipList().count) in site-packages")
                    LabeledContent("JavaScript Engine", value: "JavaScriptCore (ES6)")
                    LabeledContent("Camera Permission", value: authLabel(AVCaptureDevice.authorizationStatus(for: .video)))
                    LabeledContent("Microphone Permission", value: authLabel(AVCaptureDevice.authorizationStatus(for: .audio)))
                    LabeledContent("Free Storage", value: String(format: "%.2f GB", Double(container.workspace.availableDiskBytes()) / 1_073_741_824.0))
                }

                Section("Workflow & Security") {
                    NavigationLink("Appearance") { DeckAppearanceSettings() }
                    NavigationLink("Extra Keys") { ExtraKeySettings() }
                    NavigationLink("Remote Host") { RemoteBridgeSettings() }
                    Toggle("Face ID / Passcode Lock", isOn: Binding(
                        get: { biometrics.isEnabled },
                        set: { enabled in
                            if enabled { Task { await biometrics.enable() } }
                            else { biometrics.isEnabled = false }
                        }
                    ))
                    if let error = biometrics.lastError, !biometrics.isEnabled {
                        Text(error).font(.footnote).foregroundStyle(appearance.danger)
                    }
                    Picker("Approval policy", selection: $approvalPolicy) {
                        ForEach(ApprovalPolicy.allCases) { policy in Text(policy.rawValue).tag(policy) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(appearance.background)
            .navigationTitle("System")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editingProvider) { provider in
                ProviderEditSheet(provider: provider, initialAPIKey: apiKeyInput) { updated, newKey in
                    if updated.kind != .appleFoundation,
                       !KeychainStore.shared.save(newKey, for: updated.apiKeyKeychainID) { return false }
                    container.updateProvider(updated)
                    return true
                }
            }
        }
    }

    private func authLabel(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "Authorized"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not Requested"
        @unknown default: return "Unknown"
        }
    }
}

struct ProviderEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var provider: ProviderConfig
    @State private var apiKey: String
    @State private var feedback: String?

    let onSave: (ProviderConfig, String) -> Bool

    init(provider: ProviderConfig, initialAPIKey: String, onSave: @escaping (ProviderConfig, String) -> Bool) {
        _provider = State(initialValue: provider)
        _apiKey = State(initialValue: initialAPIKey)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Endpoint") {
                    TextField("Provider Name", text: $provider.name)
                    if provider.kind != .appleFoundation {
                        TextField("Base URL", text: $provider.baseURL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("Default Model", text: $provider.defaultModel)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } else {
                        Text("Uses Apple FoundationModels framework natively on iOS 26/27 devices with Apple Intelligence enabled.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if provider.kind != .appleFoundation {
                    Section("API Key (Keychain)") {
                        SecureField(provider.kind == .geminiNative ? "AIza... (Google AI Studio key)" : "sk-... or blank for Ollama LAN", text: $apiKey)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let feedback { Text(feedback).font(.footnote).foregroundStyle(.red).padding() }
            }
            .navigationTitle("Edit \(provider.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if onSave(provider, apiKey) { dismiss() }
                        else { feedback = "Keychain could not save this key." }
                    }
                }
            }
        }
    }
}

struct DeckAppearanceSettings: View {
    private var appearance = DeckAppearance()

    var body: some View {
        Form {
            Section("Theme Presets") {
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
                                .foregroundStyle(appearance.text)
                            Spacer()
                            if appearance.theme == item {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(appearance.accent)
                            }
                        }
                    }
                    .listRowBackground(appearance.panel)
                }
                Picker("Accent Override", selection: appearance.$accentName) {
                    ForEach(["Theme", "Mint", "Blue", "Amber", "Rose"], id: \.self) { Text($0) }
                }
                .listRowBackground(appearance.panel)
            }
            Section("Typography") {
                Picker("Monospace", selection: appearance.$fontName) {
                    Text("SF Mono").tag("System")
                    Text("Menlo").tag("Menlo-Regular")
                    Text("Courier").tag("Courier")
                }
                Stepper("Font size \(Int(appearance.fontSize)) pt", value: appearance.$fontSize, in: 11...18)
                Stepper("Line spacing \(Int(appearance.lineSpacing)) pt", value: appearance.$lineSpacing, in: 0...12)
            }
            Section("Layout & Preview") {
                Toggle("Compact spacing", isOn: appearance.$compact)
                Toggle("Liquid Glass controls (iOS 26/27)", isOn: appearance.$glass)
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
                .background(appearance.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(appearance.border, lineWidth: 0.75))
            }
        }
        .scrollContentBackground(.hidden)
        .background(appearance.background)
        .navigationTitle("Appearance")
    }
}

struct ExtraKeySettings: View {
    private var storage = ExtraKeyStorage()

    private var keys: Binding<[ExtraKey]> {
        Binding(get: { storage.keys }, set: { storage.keys = $0 })
    }

    var body: some View {
        List {
            ForEach(keys) { $key in
                VStack(alignment: .leading) {
                    TextField("Label", text: $key.label)
                    TextField("Text to insert", text: $key.insertion, axis: .vertical)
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
            Button("Add Macro", systemImage: "plus") {
                storage.keys += [ExtraKey(label: "KEY", insertion: "")]
            }
        }
        .navigationTitle("Extra Keys")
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
            TextField("HTTPS endpoint", text: $draftURL)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Bearer token", text: $token)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Save") {
                let cleaned = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
                guard RemoteHostBridge.validEndpoint(cleaned) != nil else {
                    feedback = "Enter a valid HTTPS endpoint."
                    return
                }
                guard !token.isEmpty, KeychainStore.shared.save(token, for: RemoteHostBridge.keychainAccount) else {
                    feedback = "Enter a token that can be saved to Keychain."
                    return
                }
                endpoint = cleaned
                feedback = "Saved. Use remote <command> [arguments] in Terminal."
            }
            if !feedback.isEmpty { Text(feedback).font(.footnote) }
        }
        .navigationTitle("Remote Host")
        .onAppear { draftURL = endpoint; token = KeychainStore.shared.load(RemoteHostBridge.keychainAccount) }
    }
}
