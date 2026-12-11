import SwiftUI
import SwiftTerm
import UIKit
import UniformTypeIdentifiers

struct LinuxEnvironmentsView: View {
    @EnvironmentObject private var container: AppContainer
    @ObservedObject var manager: LinuxEnvironmentManager
    private let appearance = DeckAppearance()

    @State private var renaming: InstalledLinuxEnvironment?
    @State private var renameText = ""
    @State private var deleting: InstalledLinuxEnvironment?
    @State private var terminalEnvironment: InstalledLinuxEnvironment?
    @State private var exported: URL?
    @State private var message: String?
    @State private var showImporter = false

    var body: some View {
        List {
            installedSection
            createSection
            routingSection
            if let error = manager.lastError {
                Section("Lỗi gần nhất") {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Môi trường Linux")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if manager.images.isEmpty { await manager.refreshManifest() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Tải lại danh mục", systemImage: "arrow.clockwise") {
                        Task { await manager.refreshManifest() }
                    }
                    Button("Nhập .tar.gz", systemImage: "square.and.arrow.down") {
                        showImporter = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Tùy chọn môi trường")
            }
        }
        .overlay {
            if let busy = manager.busyMessage {
                VStack(spacing: 10) {
                    ProgressView(value: manager.downloadFraction)
                        .progressViewStyle(.linear)
                        .frame(width: 220)
                    Text(busy).font(.footnote).foregroundStyle(.secondary)
                    if manager.downloadSpeed > 0 {
                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(manager.downloadSpeed), countStyle: .file))/s" +
                             (manager.downloadRemaining.map { " · còn \(Int($0)) giây" } ?? ""))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert("Đổi tên môi trường", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Tên mới", text: $renameText)
            Button("Lưu") {
                if let renaming { manager.rename(renaming, to: renameText) }
                renaming = nil
            }
            Button("Hủy", role: .cancel) { renaming = nil }
        }
        .alert("Xóa môi trường?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Xóa", role: .destructive) {
                if let deleting { Task { await manager.delete(deleting) } }
                deleting = nil
            }
            Button("Hủy", role: .cancel) { deleting = nil }
        } message: {
            Text("Toàn bộ gói đã cài trong ‘\(deleting?.name ?? "")’ sẽ bị xóa. Không thể hoàn tác.")
        }
        .sheet(item: $terminalEnvironment) { environment in
            NavigationStack {
                LinuxTerminalScreen(environment: environment, manager: manager)
                    .navigationTitle(environment.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(isPresented: Binding(get: { exported != nil }, set: { if !$0 { exported = nil } })) {
            if let url = exported {
                NavigationStack {
                    VStack(spacing: 16) {
                        Image(systemName: "shippingbox.and.arrow.backward.fill")
                            .font(.largeTitle).foregroundStyle(appearance.accent)
                        Text(url.lastPathComponent).font(.headline)
                        ShareLink(item: url) { Label("Chia sẻ tệp .tar.gz", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .navigationTitle("Xuất môi trường")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { exported = nil } } }
                }
                .presentationDetents([.medium])
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.gzip, .archive], allowsMultipleSelection: false) { result in
            do {
                if let url = try result.get().first {
                    _ = try manager.importArchive(from: url, name: url.deletingPathExtension().lastPathComponent)
                }
            } catch {
                message = error.localizedDescription
            }
        }
        .alert("Môi trường", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Đóng") { message = nil }
        } message: { Text(message ?? "") }
    }

    private var installedSection: some View {
        Section("Đã cài (\(manager.environments.count))") {
            if manager.environments.isEmpty {
                Text("Chưa có môi trường. Chọn một image bên dưới để tạo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(manager.environments) { environment in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "shippingbox.fill").foregroundStyle(appearance.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(environment.name).font(.headline)
                            Text("\(environment.distribution) \(environment.version) · i386 · iSH" +
                                 (environment.sizeBytes.map { " · \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if environment.isDefault {
                            Text("MẶC ĐỊNH")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(appearance.accent.opacity(0.18), in: Capsule())
                        }
                    }
                    HStack(spacing: 14) {
                        Button {
                            terminalEnvironment = environment
                        } label: {
                            Label("Mở terminal", systemImage: "terminal")
                        }
                        .buttonStyle(.borderless)
                        Button {
                            do {
                                exported = try manager.export(environment)
                            } catch {
                                message = error.localizedDescription
                            }
                        } label: {
                            Label("Xuất", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button {
                            do {
                                _ = try manager.snapshot(environment)
                                message = "Đã tạo bản chụp thư mục cho ‘\(environment.name)’."
                            } catch {
                                message = error.localizedDescription
                            }
                        } label: {
                            Label("Chụp", systemImage: "camera.aperture")
                        }
                        .buttonStyle(.borderless)
                        Menu {
                            Button {
                                manager.setDefault(environment)
                            } label: {
                                Label("Đặt làm mặc định", systemImage: "star")
                            }
                            Button {
                                guard let snapshot = manager.latestSnapshot(for: environment) else {
                                    message = "Chưa có bản chụp nào cho ‘\(environment.name)’."
                                    return
                                }
                                do {
                                    try manager.restore(environment, from: snapshot)
                                    message = "Đã khôi phục ‘\(environment.name)’ từ \(snapshot.lastPathComponent)."
                                } catch {
                                    message = error.localizedDescription
                                }
                            } label: {
                                Label("Khôi phục bản chụp gần nhất", systemImage: "arrow.uturn.backward")
                            }
                            Button {
                                renaming = environment
                                renameText = environment.name
                            } label: {
                                Label("Đổi tên", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deleting = environment
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Tùy chọn cho \(environment.name)")
                    }
                    .font(.caption)
                }
                .padding(.vertical, 3)
            }
        }
    }

    private var createSection: some View {
        Section("Tạo môi trường mới") {
            if manager.images.isEmpty {
                Text("Chưa có danh mục image. Bấm nút tải lại ở góc trên, hoặc build kèm Resources/environments.json.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(manager.images) { image in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(image.name).font(.subheadline.weight(.semibold))
                        Text("\(image.distribution) \(image.version) · \(ByteCountFormatter.string(fromByteCount: image.size, countStyle: .file)) · \(image.note)")
                            .font(.caption2).foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if manager.isInstalled(image) {
                        Label("Đã cài", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    } else {
                        Button("Tạo") {
                            Task { await manager.install(image) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manager.busyMessage != nil || image.url.isEmpty)
                    }
                }
            }
            NavigationLink {
                RouteSettingsView()
            } label: {
                Label("Định tuyến lệnh (native / giả lập / remote)", systemImage: "arrow.triangle.branch")
                    .font(.subheadline)
            }
        }
    }

    private var routingSection: some View {
        Section("Ghi chú") {
            Text("apt/apt-get trong Terminal luôn thao tác trên môi trường mặc định (Alpine + apk). Gói Python thuần vẫn dùng `pkg install`.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct RouteSettingsView: View {
    @EnvironmentObject private var container: AppContainer
    private let appearance = DeckAppearance()
    @State private var overrides: [String: String] = [:]
    @State private var filter = ""

    var body: some View {
        List {
            Section("Ưu tiên chung") {
                Toggle("Ưu tiên máy từ xa khi có SSH/Bridge", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: "agentdeck.preferRemote") },
                    set: { value in
                        UserDefaults.standard.set(value, forKey: "agentdeck.preferRemote")
                        container.shell.setPreferRemote(value)
                    }
                ))
            }
            Section("Theo lệnh") {
                ForEach(filteredCommands, id: \.self) { command in
                    HStack {
                        Text(command).font(.callout.monospaced())
                        Spacer()
                        Menu(currentLabel(command)) {
                            Button("Tự động") { set(nil, command) }
                            Button("Native") { set(.native, command) }
                            Button("Giả lập") { set(.emulated, command) }
                            Button("Remote") { set(.remote, command) }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .searchable(text: $filter, prompt: "Lọc lệnh")
        .navigationTitle("Định tuyến lệnh")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { overrides = container.shell.routeOverrides() }
    }

    private var filteredCommands: [String] {
        let commands = container.shell.availableRouteCommands()
        if filter.isEmpty { return commands }
        return commands.filter { $0.localizedCaseInsensitiveContains(filter) }
    }

    private func currentLabel(_ command: String) -> String {
        guard let raw = overrides[command], let kind = EngineKind(rawValue: raw) else { return "Tự động" }
        return kind == .emulated ? "Giả lập" : kind.label.capitalized
    }

    private func set(_ kind: EngineKind?, _ command: String) {
        container.shell.setRouteOverride(kind, command: command)
        overrides = container.shell.routeOverrides()
    }
}

private struct LinuxTerminalScreen: View {
    let environment: InstalledLinuxEnvironment
    @ObservedObject var manager: LinuxEnvironmentManager
    @Environment(\.dismiss) private var dismiss
    private let appearance = DeckAppearance()
    @State private var error: String?
    @State private var bridge = LinuxTerminalBridge()

    var body: some View {
        Group {
            if let error {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).font(.footnote).multilineTextAlignment(.center).padding(.horizontal)
                    Button("Đóng") { dismiss() }
                }
            } else {
                LinuxTerminalRepresentable(environment: environment, manager: manager, bridge: bridge, error: $error)
                    .background(appearance.background)
            }
        }
        .navigationTitle(environment.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    bridge.session?.write(Data([0x03]))
                } label: { Image(systemName: "stop.circle") }
                .disabled(bridge.session == nil)
                .accessibilityLabel("Dừng lệnh đang chạy")
                Button {
                    bridge.session?.hangup()
                    dismiss()
                } label: { Image(systemName: "xmark.circle") }
                .accessibilityLabel("Đóng terminal")
            }
        }
    }
}

private final class LinuxTerminalBridge {
    var session: PTYSession?
    var coordinator: LinuxTerminalRepresentable.Coordinator?
}

private struct LinuxTerminalRepresentable: UIViewRepresentable {
    let environment: InstalledLinuxEnvironment
    let manager: LinuxEnvironmentManager
    let bridge: LinuxTerminalBridge
    @Binding var error: String?

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(bridge: bridge, error: $error)
        bridge.coordinator = coordinator
        return coordinator
    }

    func makeUIView(context: Context) -> LinuxTerminalHostView {
        let view = LinuxTerminalHostView(frame: .zero, font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        view.terminalDelegate = context.coordinator
        view.nativeBackgroundColor = UIColor(DeckAppearance().background)
        view.nativeForegroundColor = UIColor(DeckAppearance().text)
        context.coordinator.attach(view: view, environment: environment, manager: manager)
        return view
    }

    func updateUIView(_ uiView: LinuxTerminalHostView, context: Context) {
        context.coordinator.attach(view: uiView, environment: environment, manager: manager)
    }

    static func dismantleUIView(_ uiView: LinuxTerminalHostView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        private weak var terminal: LinuxTerminalHostView?
        private let bridge: LinuxTerminalBridge
        private let errorBinding: Binding<String?>
        private var started = false
        private var pump: Task<Void, Never>?

        init(bridge: LinuxTerminalBridge, error: Binding<String?>) {
            self.bridge = bridge
            self.errorBinding = error
        }

        func attach(view: LinuxTerminalHostView, environment: InstalledLinuxEnvironment, manager: LinuxEnvironmentManager) {
            terminal = view
            guard !started else { return }
            started = true
            Task { @MainActor in
                guard let engine = manager.engine(for: environment) else {
                    errorBinding.wrappedValue = "Không tìm thấy image của môi trường này."
                    return
                }
                do {
                    let cols = max(40, Int(view.bounds.width / 7))
                    let rows = max(10, Int(view.bounds.height / 16))
                    let session = try await engine.openInteractivePTY(cols: cols, rows: rows)
                    bridge.session = session
                    pump = Task.detached { [weak self] in
                        while !Task.isCancelled {
                            guard let data = session.read(maxBytes: 8192) else { break }
                            if data.isEmpty {
                                if session.status >= 0 { break }
                                continue
                            }
                            if let text = String(data: data, encoding: .utf8) {
                                await MainActor.run { self?.terminal?.feed(text: text) }
                            }
                        }
                        await MainActor.run { self?.terminal?.feed(text: "\r\n[phiên đã kết thúc]\r\n") }
                    }
                } catch {
                    errorBinding.wrappedValue = error.localizedDescription
                }
            }
        }

        func stop() {
            pump?.cancel()
            bridge.session?.hangup()
            bridge.session = nil
        }

        func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
            _ = bridge.session?.write(Data(data))
        }

        func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {
            bridge.session?.resize(cols: newCols, rows: newRows)
        }

        func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}
        func scrolled(source: SwiftTerm.TerminalView, position: Double) {}
        func requestOpenLink(source: SwiftTerm.TerminalView, request: TerminalLinkRequest) {}
        func bell(source: SwiftTerm.TerminalView) {}
        func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
            UIPasteboard.general.string = String(data: content, encoding: .utf8)
        }
        func clipboardRead(source: SwiftTerm.TerminalView) -> Data? {
            UIPasteboard.general.string?.data(using: .utf8)
        }
        func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
    }
}

private final class LinuxTerminalHostView: SwiftTerm.TerminalView {}
