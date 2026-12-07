import SwiftUI
import QuickLook
import UIKit

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.replaceURL(url) { controller.reloadData() }
    }

    static func dismantleUIViewController(_ controller: QLPreviewController, coordinator: Coordinator) {
        controller.dataSource = nil
        coordinator.releaseScope()
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    @MainActor
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private var url: URL
        private var hasScope: Bool
        init(url: URL) {
            self.url = url
            hasScope = url.startAccessingSecurityScopedResource()
        }

        func replaceURL(_ next: URL) -> Bool {
            guard next != url else { return false }
            releaseScope()
            url = next
            hasScope = next.startAccessingSecurityScopedResource()
            return true
        }

        func releaseScope() {
            if hasScope { url.stopAccessingSecurityScopedResource(); hasScope = false }
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            QLPreviewController.canPreview(url as NSURL) ? 1 : 0
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }

}

struct HexInspectorView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var offset: UInt64 = 0
    @State private var page: HexPageResult?
    @State private var sha256 = "Computing..."
    @State private var machO: MachOSummary?
    @State private var errorText: String?
    private let pageSize: UInt64 = 2048
    private let appearance = DeckAppearance()

    init(url: URL) { self.url = url }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(url.lastPathComponent)
                            .font(.subheadline.monospaced().weight(.semibold))
                            .foregroundStyle(appearance.text)
                        Spacer()
                        if let page {
                            Text("\(page.totalSize) bytes")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Text("SHA-256: \(sha256.prefix(24))...")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Copy SHA") { UIPasteboard.general.string = sha256 }
                            .disabled(sha256.count != 64)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appearance.accent)
                    }
                    if let machO {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(machO.format) · \(machO.fileType) · [\(machO.architectures.joined(separator: ", "))] · Signature command: \(machO.hasCodeSignature ? "Yes" : "No")")
                                .font(.caption2.monospaced())
                                .foregroundStyle(appearance.info)
                            if !machO.dylibs.isEmpty {
                                DisclosureGroup("Linked Dylibs (\(machO.dylibs.count))") {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 2) {
                                            ForEach(machO.dylibs, id: \.self) { lib in
                                                Text(lib)
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.secondary)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                    .frame(maxHeight: 120)
                                }
                                .font(.caption2.weight(.semibold))
                            }
                        }
                        .padding(8)
                        .background(appearance.background, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(12)
                .background(appearance.panel)

                Divider().overlay(appearance.border)

                if let errorText {
                    ContentUnavailableView("Cannot inspect file", systemImage: "exclamationmark.triangle", description: Text(errorText))
                } else if let page {
                    ScrollView([.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(page.lines.enumerated()), id: \.offset) { _, line in
                                Text(verbatim: line)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(appearance.text)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(12)
                    }
                    .background(appearance.background)

                    Divider().overlay(appearance.border)

                    HStack {
                        Button("Prev 2KB") {
                            offset = offset >= pageSize ? offset - pageSize : 0
                        }
                        .disabled(offset == 0)
                        Spacer()
                        Text(String(format: "0x%llX / 0x%llX", offset, page.totalSize))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Next 2KB") {
                            if page.totalSize > offset && page.totalSize - offset > pageSize {
                                offset += pageSize
                                }
                        }
                        .disabled(page.totalSize <= offset || page.totalSize - offset <= pageSize)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(appearance.panel)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Hex & Binary Inspector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task(id: offset) {
                let fileURL = url
                let position = offset
                let length = Int(pageSize)
                let result = await Task.detached(priority: .utility) {
                    Result { try FileInspectorService.hexDump(url: fileURL, offset: position, length: length) }
                }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let page): self.page = page; errorText = nil
                case .failure(let error): errorText = error.localizedDescription
                }
            }
            .task(id: url) {
                let fileURL = url
                let work = Task.detached(priority: .utility) {
                    (try? FileInspectorService.sha256Hex(url: fileURL), FileInspectorService.inspectMachO(url: fileURL))
                }
                let computed = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                sha256 = computed.0 ?? "Unavailable"
                machO = computed.1
            }
        }
    }
}

struct PlistEditorView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var xmlText = ""
    @State private var originalFormat: PropertyListSerialization.PropertyListFormat?
    @State private var statusMessage: String?
    @State private var loadedXML = ""
    @State private var isError = false
    private let appearance = DeckAppearance()
    private var isEditable: Bool { originalFormat == .binary || originalFormat == .xml }

    init(url: URL) { self.url = url }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(originalFormat == .binary ? "Binary Plist" : (originalFormat == .openStep ? "OpenStep Plist (read-only)" : "XML Plist"))
                        .font(.caption.monospaced())
                        .foregroundStyle(appearance.info)
                    Spacer()
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(isError ? appearance.danger : appearance.accent)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(appearance.panel)

                TextEditor(text: $xmlText)
                    .disabled(!isEditable)
                    .font(appearance.mono)
                    .scrollContentBackground(.hidden)
                    .background(appearance.background)
                    .foregroundStyle(appearance.text)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!isEditable || loadedXML == xmlText)
                }
            }
            .task(id: url) { await load() }
        }
    }

    private func load() async {
        let fileURL = url
        do {
            let loaded = try await Task.detached(priority: .utility) {
                try FileInspectorService.readPlistAsXML(url: fileURL)
            }.value
            try Task.checkCancellation()
            xmlText = loaded.xml
            loadedXML = loaded.xml
            originalFormat = loaded.format
        } catch {
            statusMessage = error.localizedDescription
            isError = true
        }
    }

    private func save() {
        guard isEditable, let originalFormat else { return }
        do {
            let latest = try FileInspectorService.readPlistAsXML(url: url)
            guard latest.format == originalFormat, latest.xml == loadedXML else { throw WorkspaceError.changedFile }
            try FileInspectorService.writeXMLToPlist(xml: xmlText, to: url, format: originalFormat)
            loadedXML = try FileInspectorService.readPlistAsXML(url: url).xml
            xmlText = loadedXML
            statusMessage = "Saved"
            isError = false
        } catch {
            statusMessage = "Invalid plist: \(error.localizedDescription)"
            isError = true
        }
    }
}

struct SQLiteBrowserView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var tables: [String] = []
    @State private var query = ""
    @State private var result: SQLiteQueryResult?
    @State private var queryTask: Task<Void, Never>?
    private let appearance = DeckAppearance()

    init(url: URL) { self.url = url }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tables, id: \.self) { table in
                            Button(table) {
                                selectTable(table)
                            }
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(appearance.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(appearance.panel, in: Capsule())
                        }
                    }
                    .padding(12)
                }

                HStack(spacing: 8) {
                    TextField("SELECT * FROM ...", text: $query)
                        .font(.caption.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(10)
                        .background(appearance.panel, in: RoundedRectangle(cornerRadius: 10))
                    Button("Run") { runQuery() }
                        .buttonStyle(.borderedProminent)
                        .tint(appearance.accent)
                        .disabled(queryTask != nil || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                Divider().overlay(appearance.border)

                if let result {
                    if let err = result.error {
                        Text(err)
                            .font(.caption.monospaced())
                            .foregroundStyle(appearance.danger)
                            .padding()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else if result.rows.isEmpty {
                        ContentUnavailableView("0 rows returned", systemImage: "tablecells")
                    } else {
                        ScrollView([.horizontal, .vertical]) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 12) {
                                    ForEach(Array(result.columns.enumerated()), id: \.offset) { _, col in
                                        Text(col)
                                            .font(.caption.monospaced().weight(.bold))
                                            .foregroundStyle(appearance.accent)
                                            .frame(minWidth: 110, alignment: .leading)
                                    }
                                }
                                .padding(.bottom, 4)
                                Divider().overlay(appearance.border)
                                ForEach(Array(result.rows.enumerated()), id: \.offset) { _, row in
                                    HStack(spacing: 12) {
                                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                            Text(cell)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(appearance.text)
                                                .lineLimit(2)
                                                .frame(minWidth: 110, alignment: .leading)
                                        }
                                    }
                                    Divider().overlay(appearance.border.opacity(0.5))
                                }
                            }
                            .padding(12)
                        }
                    }
                } else {
                    ContentUnavailableView("Select a table above", systemImage: "cylinder.split.1x2", description: Text("\(tables.count) table(s) found"))
                }
            }
            .background(appearance.background)
            .navigationTitle(url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task(id: url) {
                let fileURL = url
                let work = Task.detached(priority: .utility) { SQLiteInspector.tables(url: fileURL) }
                let loaded = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                tables = loaded.rows.compactMap(\.first)
                if let first = tables.first { selectTable(first) }
                else if loaded.error != nil { result = loaded }
            }
            .onDisappear {
                queryTask?.cancel()
                queryTask = nil
            }
        }
    }

    private func selectTable(_ name: String) {
        let escaped = name.replacingOccurrences(of: "\"", with: "\"\"")
        query = "SELECT * FROM \"\(escaped)\" LIMIT 50;"
        runQuery()
    }

    private func runQuery() {
        queryTask?.cancel()
        let fileURL = url
        let sql = query
        queryTask = Task {
            let work = Task.detached(priority: .utility) { SQLiteInspector.query(url: fileURL, sql: sql) }
            let rows = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            result = rows
            queryTask = nil
        }
    }
}
