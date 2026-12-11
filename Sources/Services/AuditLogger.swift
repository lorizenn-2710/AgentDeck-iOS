import Foundation
import Combine

@MainActor
final class AuditLogger: ObservableObject {
    @Published private(set) var entries: [AuditLogEntry] = []

    private let workspace: WorkspaceStore
    private let maxEntries = 300
    private let fileName = "audit_logs.json"
    var onEntry: ((AuditLogEntry) -> Void)?

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        if let saved = workspace.loadJSON([AuditLogEntry].self, fileName: fileName) {
            self.entries = saved
        }
    }

    func log(_ category: AuditCategory, _ summary: String, detail: String = "", isError: Bool = false) {
        let entry = AuditLogEntry(category: category,
                                  summary: SecretRedactor.redact(summary),
                                  detail: SecretRedactor.redact(detail),
                                  isError: isError)
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        workspace.saveJSON(entries, fileName: fileName)
        onEntry?(entry)
    }

    func clear() {
        entries.removeAll()
        workspace.saveJSON(entries, fileName: fileName)
    }
}
