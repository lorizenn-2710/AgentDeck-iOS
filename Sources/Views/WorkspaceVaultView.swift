import SwiftUI
import AVKit
import UniformTypeIdentifiers
import UIKit

struct InspectorFileTarget: Identifiable {
    let id = UUID()
    let url: URL
}

struct WorkspaceVaultView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var camera: BlackoutCameraService
    @EnvironmentObject private var webServer: WebDevServerService
    @EnvironmentObject private var audit: AuditLogger

    @State private var segment = 0
    @State private var files: [WorkspaceFileItem] = []
    @State private var searchText = ""
    @State private var selectedFilePath: String?
    @State private var editorContent = ""
    @State private var showEditor = false
    @State private var showNewFileSheet = false
    @State private var showImportFile = false
    @State private var newFileName = "script.py"
    @State private var playingRecording: RecordingItem?
    @State private var hexTarget: InspectorFileTarget?
    @State private var plistTarget: InspectorFileTarget?
    @State private var sqliteTarget: InspectorFileTarget?
    @State private var quickLookTarget: InspectorFileTarget?
    @State private var original = ""
    @State private var errorMessage: String?
    @State private var findRequest = 0
    @State private var pendingDelete: WorkspaceFileItem?
    private var appearance = DeckAppearance()
    private var language: String { URL(fileURLWithPath: selectedFilePath ?? "").pathExtension.lowercased() }

    private var filteredFiles: [WorkspaceFileItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return files }
        return files.filter { $0.relativePath.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if webServer.isRunning {
                    HStack(spacing: 8) {
                        Circle().fill(appearance.accent).frame(width: 8, height: 8)
                        Text("HTTP Server: \(webServer.lanURLString ?? webServer.localURLString)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(appearance.accent)
                            .lineLimit(1)
                        Spacer()
                        Button("Copy") { UIPasteboard.general.string = webServer.lanURLString ?? webServer.localURLString }
                            .font(.caption2.weight(.semibold))
                        Button("Stop") { webServer.stop() }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appearance.danger)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(appearance.accent.opacity(0.12))
                }

                Picker("Section", selection: $segment) {
                    Text("Files").tag(0)
                    Text("Videos (\(camera.recordings.count))").tag(1)
                    Text("Audit Log").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(12)

                if segment == 0 {
                    filesList
                } else if segment == 1 {
                    recordingsList
                } else {
                    auditLogList
                }
            }
            .scrollContentBackground(.hidden)
            .background(appearance.background)
            .navigationTitle("Files")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Filter files")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Camera", systemImage: "video") { container.showCamera = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if segment == 0 {
                        Menu {
                            Button("New File", systemImage: "doc.badge.plus") { showNewFileSheet = true }
                            Button("Import from iOS Files", systemImage: "square.and.arrow.down") { showImportFile = true }
                            Divider()
                            Button(
                                webServer.isRunning ? "Stop Local HTTP Server" : "Start Local HTTP Server (:8080)",
                                systemImage: webServer.isRunning ? "wifi.slash" : "wifi"
                            ) {
                                if webServer.isRunning { webServer.stop() }
                                else { _ = webServer.start(relativeDir: "", port: 8080) }
                            }
                            Button("Refresh", systemImage: "arrow.clockwise") { refreshFiles() }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(appearance.accent)
                        }
                    } else if segment == 1 {
                        Button {
                            camera.refreshRecordings()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    } else {
                        Button("Clear", role: .destructive) {
                            audit.clear()
                        }
                    }
                }
            }
            .onAppear {
                refreshFiles()
                camera.refreshRecordings()
                consumePendingPath()
            }
            .onChange(of: container.pendingVaultOpenPath) { _, _ in
                consumePendingPath()
            }
            .fileImporter(isPresented: $showImportFile, allowedContentTypes: [.item]) { result in
                do {
                    let source = try result.get()
                    let access = source.startAccessingSecurityScopedResource()
                    defer { if access { source.stopAccessingSecurityScopedResource() } }
                    let dst = try container.workspace.resolveWorkspacePath("imports/\(source.lastPathComponent)")
                    try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: dst.path) {
                        try FileManager.default.removeItem(at: dst)
                    }
                    try FileManager.default.copyItem(at: source, to: dst)
                    refreshFiles()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .sheet(isPresented: $showEditor) {
                NavigationStack {
                    VaultCodeEditor(text: $editorContent, pointSize: appearance.pointSize,
                        fontName: appearance.fontName, lineSpacing: appearance.lineSpacing,
                        color: UIColor(appearance.text), language: language, findRequest: findRequest)
                        .background(appearance.background)
                        .navigationTitle(selectedFilePath ?? "Edit File")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { showEditor = false }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Save") { saveEditor() }.disabled(original == editorContent)
                            }
                            ToolbarItemGroup(placement: .bottomBar) {
                                Button("Find", systemImage: "magnifyingglass") { findRequest += 1 }
                                    .keyboardShortcut("f", modifiers: .command)
                                Spacer()
                                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = editorContent }
                                Button("Paste", systemImage: "doc.on.clipboard") { editorContent += UIPasteboard.general.string ?? "" }
                                ShareLink(item: editorContent) { Label("Share", systemImage: "square.and.arrow.up") }
                                if ["py", "js"].contains(language) {
                                    Button("Run", systemImage: "play") {
                                        container.runSnippet(editorContent, language: language, path: selectedFilePath)
                                        showEditor = false
                                    }.disabled(container.terminalTask != nil)
                                }
                            }
                        }
                        .alert("Workspace File", isPresented: errorPresented) {
                            Button("OK") { errorMessage = nil }
                        } message: { Text(errorMessage ?? "") }
                }
            }
            .sheet(item: $hexTarget) { target in HexInspectorView(url: target.url) }
            .sheet(item: $plistTarget) { target in PlistEditorView(url: target.url) }
            .sheet(item: $sqliteTarget) { target in SQLiteBrowserView(url: target.url) }
            .sheet(item: $quickLookTarget) { target in
                NavigationStack {
                    QuickLookPreview(url: target.url)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(target.url.lastPathComponent)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { quickLookTarget = nil } }
                        }
                }
            }
            .navigationDestination(isPresented: $container.showCamera) {
                BlackoutCameraView().onDisappear { camera.stopSession() }
            }
            .alert("Workspace", isPresented: errorPresented) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
            .confirmationDialog("Delete this file?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), presenting: pendingDelete) { item in
                Button("Delete", role: .destructive) {
                    do { try container.workspace.deleteFile(item.relativePath); refreshFiles() }
                    catch { errorMessage = error.localizedDescription }
                    pendingDelete = nil
                }
            } message: { item in Text(item.relativePath) }
            .sheet(isPresented: $showNewFileSheet) {
                NavigationStack {
                    Form {
                        TextField("Relative path (e.g. notes/test.md or hello.py)", text: $newFileName)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    .navigationTitle("New Workspace File")
                    .alert("New File", isPresented: errorPresented) {
                        Button("OK") { errorMessage = nil }
                    } message: { Text(errorMessage ?? "") }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showNewFileSheet = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Create") {
                                let clean = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !clean.isEmpty else { return }
                                do {
                                    try container.workspace.createFile(clean, content: "")
                                    refreshFiles()
                                    showNewFileSheet = false
                                    openEditor(clean)
                                } catch { errorMessage = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            .sheet(item: $playingRecording) { rec in
                NavigationStack {
                    VideoPlayer(player: AVPlayer(url: rec.url))
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(rec.fileName)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                ShareLink(item: rec.url) {
                                    Image(systemName: "square.and.arrow.up")
                                }
                            }
                        }
                }
            }
        }
    }

    private var filesList: some View {
        List {
            if filteredFiles.isEmpty {
                Text("No files match. Tap + to create or import files from iOS Files.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(appearance.panel)
            } else {
                ForEach(filteredFiles) { item in
                    Button {
                        if !item.isDirectory {
                            openSmart(item.relativePath)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: iconFor(item))
                                .foregroundStyle(colorFor(item))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.relativePath)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(appearance.text)
                                Text("\(item.sizeBytes) bytes")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .listRowBackground(appearance.panel)
                    .contextMenu {
                        if !item.isDirectory, let url = try? container.workspace.resolveWorkspacePath(item.relativePath) {
                            Button("Edit as Text / Code", systemImage: "pencil") { openEditor(item.relativePath) }
                            Button("Hex & Mach-O Inspector", systemImage: "memorychip") { hexTarget = InspectorFileTarget(url: url) }
                            Button("Plist Editor", systemImage: "list.bullet.rectangle") { plistTarget = InspectorFileTarget(url: url) }
                            Button("SQLite Browser", systemImage: "cylinder.split.1x2") { sqliteTarget = InspectorFileTarget(url: url) }
                            Button("QuickLook Preview", systemImage: "eye") { quickLookTarget = InspectorFileTarget(url: url) }
                            ShareLink(item: url) { Label("Share / Export", systemImage: "square.and.arrow.up") }
                        }
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = item }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { pendingDelete = item }
                    }
                }
            }
        }
    }

    private var recordingsList: some View {
        List {
            if camera.recordings.isEmpty {
                Text("No videos yet. Open Camera or run `cam rec --blackout` in Terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(appearance.panel)
            } else {
                ForEach(camera.recordings) { rec in
                    HStack {
                        Button {
                            playingRecording = rec
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(appearance.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.fileName)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(appearance.text)
                                    Text(String(format: "%.1fs · %.2f MB", rec.durationSeconds, Double(rec.sizeBytes) / 1_048_576.0))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        Button {
                            camera.exportToPhotos(rec.url)
                        } label: {
                            Image(systemName: "photo.badge.plus")
                                .foregroundStyle(appearance.info)
                        }
                        .buttonStyle(.borderless)
                    }
                    .listRowBackground(appearance.panel)
                    .swipeActions {
                        Button("Delete", role: .destructive) { camera.deleteRecording(rec) }
                    }
                }
            }
        }
    }

    private var auditLogList: some View {
        List(audit.entries) { entry in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("[\(entry.category.rawValue.uppercased())]")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(entry.isError ? appearance.danger : appearance.accent)
                    Text(entry.summary)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(appearance.text)
                    Spacer()
                    Text(entry.timestamp, style: .time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                }
            }
            .padding(.vertical, 2)
            .listRowBackground(appearance.panel)
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func consumePendingPath() {
        if let pending = container.pendingVaultOpenPath {
            container.pendingVaultOpenPath = nil
            openSmart(pending)
        }
    }

    private func openSmart(_ path: String) {
        guard let url = try? container.workspace.resolveWorkspacePath(path) else {
            openEditor(path)
            return
        }
        let ext = url.pathExtension.lowercased()
        if ext == "plist" {
            plistTarget = InspectorFileTarget(url: url)
        } else if ["sqlite", "sqlite3", "db"].contains(ext) {
            sqliteTarget = InspectorFileTarget(url: url)
        } else if ["pdf", "png", "jpg", "jpeg", "heic", "webp", "gif", "docx", "xlsx", "pptx", "mp4", "mov", "m4a", "wav"].contains(ext) {
            quickLookTarget = InspectorFileTarget(url: url)
        } else if ["ipa", "dylib", "so", "bin", "wasm", "zip", "deb"].contains(ext) {
            hexTarget = InspectorFileTarget(url: url)
        } else {
            openEditor(path)
        }
    }

    private func openEditor(_ path: String) {
        do {
            let file = try container.workspace.resolveWorkspacePath(path)
            let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard bytes <= 512_000 else {
                hexTarget = InspectorFileTarget(url: file)
                return
            }
            let text = try container.workspace.readFile(path)
            original = text
            editorContent = text
            selectedFilePath = path
            findRequest = 0
            showEditor = true
        } catch {
            if let file = try? container.workspace.resolveWorkspacePath(path) {
                hexTarget = InspectorFileTarget(url: file)
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func saveEditor() {
        guard let path = selectedFilePath else { return }
        do {
            try container.workspace.replaceFile(path, expected: original, content: editorContent)
            original = editorContent
            refreshFiles()
        } catch { errorMessage = error.localizedDescription }
    }

    private func refreshFiles() {
        files = container.workspace.listAllFilesRecursive()
    }

    private func iconFor(_ item: WorkspaceFileItem) -> String {
        if item.isDirectory { return "folder.fill" }
        switch URL(fileURLWithPath: item.relativePath).pathExtension.lowercased() {
        case "py", "js", "ts", "swift", "c", "cpp", "html", "css": return "chevron.left.forwardslash.chevron.right"
        case "plist": return "list.bullet.rectangle.fill"
        case "sqlite", "sqlite3", "db": return "cylinder.split.1x2.fill"
        case "ipa", "zip", "deb", "wasm", "dylib": return "archivebox.fill"
        case "pdf", "png", "jpg", "jpeg", "heic": return "photo.fill"
        default: return "doc.text.fill"
        }
    }

    private func colorFor(_ item: WorkspaceFileItem) -> Color {
        if item.isDirectory { return appearance.warning }
        switch URL(fileURLWithPath: item.relativePath).pathExtension.lowercased() {
        case "plist", "sqlite", "sqlite3", "db": return appearance.info
        case "ipa", "dylib", "wasm": return Color(hex: 0xC8A9FF)
        default: return appearance.accent
        }
    }
}
