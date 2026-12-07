import Foundation
import Combine
import Darwin
import UIKit

enum DiagnosticSeverity: String, Codable, CaseIterable, Identifiable {
    case info
    case warning
    case error
    case fatal

    var id: String { rawValue }
}

enum DiagnosticSubsystem: String, Codable, CaseIterable, Identifiable {
    case app
    case agent
    case shell
    case python
    case web
    case camera
    case audio
    case auth
    case selfTest = "self_test"

    var id: String { rawValue }
}

struct DiagnosticEvent: Codable, Identifiable, Equatable {
    var id = UUID()
    var timestamp = Date()
    var severity: DiagnosticSeverity
    var subsystem: DiagnosticSubsystem
    var summary: String
    var detail: String
    var appVersion: String
}

private enum CrashBreadcrumbStorage {
    static var crashURL: URL?

    static func installHandler(at url: URL) {
        crashURL = url
        NSSetUncaughtExceptionHandler { exception in
            guard let url = CrashBreadcrumbStorage.crashURL else { return }
            let payload: [String: String] = [
                "timestamp": ISO8601DateFormatter().string(from: Date()),
                "name": exception.name.rawValue,
                "reason": exception.reason ?? "Uncaught NSException",
                "stack": exception.callStackSymbols.prefix(24).joined(separator: "\n")
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: [.atomic])
            }
        }
    }
}

@MainActor
final class DiagnosticsStore: ObservableObject {
    @Published private(set) var events: [DiagnosticEvent] = []

    private let workspace: WorkspaceStore
    private let ringFile = ".agentdeck/diagnostics.json"
    private let crashFile = ".agentdeck/last_crash.json"
    private let maxEvents = 1_500

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        if let saved = workspace.loadJSON([DiagnosticEvent].self, fileName: ringFile) {
            events = saved
        }
        let crashURL = workspace.filesRootURL.appendingPathComponent(crashFile)
        importPreviousCrashIfPresent(at: crashURL)
        CrashBreadcrumbStorage.installHandler(at: crashURL)
    }

    var errorCount: Int {
        events.filter { $0.severity == .error || $0.severity == .fatal }.count
    }

    func record(
        _ severity: DiagnosticSeverity,
        _ subsystem: DiagnosticSubsystem,
        _ summary: String,
        detail: String = ""
    ) {
        let clippedDetail = String(detail.prefix(6_000))
        let event = DiagnosticEvent(
            severity: severity,
            subsystem: subsystem,
            summary: String(summary.prefix(300)),
            detail: clippedDetail,
            appVersion: Self.appVersionLabel()
        )
        events.insert(event, at: 0)
        if events.count > maxEvents {
            events = Array(events.prefix(maxEvents))
        }
        persist()
    }

    func recentEvents(
        severity: DiagnosticSeverity? = nil,
        subsystem: DiagnosticSubsystem? = nil,
        limit: Int = 50
    ) -> [DiagnosticEvent] {
        let filtered = events.filter { item in
            (severity == nil || item.severity == severity) &&
            (subsystem == nil || item.subsystem == subsystem)
        }
        return Array(filtered.prefix(max(1, min(300, limit))))
    }

    func clear() {
        events.removeAll()
        persist()
    }

    func deviceTelemetry() -> [String: String] {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let residentMB = kerr == KERN_SUCCESS
            ? String(format: "%.1f MB", Double(info.resident_size) / 1_048_576.0)
            : "unknown"
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        let diskGB = String(format: "%.2f GB", Double(workspace.availableDiskBytes()) / 1_073_741_824.0)
        return [
            "appVersion": Self.appVersionLabel(),
            "osVersion": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            "deviceModel": UIDevice.current.model,
            "residentMemory": residentMB,
            "thermalState": thermal,
            "freeDisk": diskGB,
            "diagnosticEvents": "\(events.count)",
            "errorsAndFatals": "\(errorCount)"
        ]
    }

    func generateFixReport(tests: [SelfTestCaseResult]) -> (path: String, markdown: String) {
        let telemetry = deviceTelemetry()
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let reportPath = "reports/fix-report-\(stamp).md"

        var lines: [String] = [
            "# AgentDeck-iOS Diagnostic & Self-Test Fix Report",
            "- Generated: \(formatter.string(from: Date()))",
            "- App Version: \(telemetry["appVersion"] ?? "")",
            "- OS / Device: \(telemetry["osVersion"] ?? "") (\(telemetry["deviceModel"] ?? ""))",
            "- Memory / Thermal / Free Disk: \(telemetry["residentMemory"] ?? "") · \(telemetry["thermalState"] ?? "") · \(telemetry["freeDisk"] ?? "")",
            ""
        ]

        if !tests.isEmpty {
            lines.append("## Self-Test Results")
            for item in tests {
                let mark = item.passed ? "PASS" : "FAIL"
                lines.append("- [\(mark)] `\(item.name)` (\(item.durationMs) ms): \(item.detail)")
            }
            lines.append("")
        }

        let problems = recentEvents(limit: 40).filter { $0.severity == .fatal || $0.severity == .error || $0.severity == .warning }
        lines.append("## Recent Errors, Warnings & Crashes (\(problems.count))")
        if problems.isEmpty {
            lines.append("- No errors or crashes recorded.")
        } else {
            for event in problems {
                lines.append("### [\(event.severity.rawValue.uppercased())] `\(event.subsystem.rawValue)` — \(event.summary)")
                lines.append("- Time: \(formatter.string(from: event.timestamp)) · Build: \(event.appVersion)")
                if !event.detail.isEmpty {
                    lines.append("```text\n\(event.detail)\n```")
                }
            }
        }

        let markdown = lines.joined(separator: "\n") + "\n"
        try? workspace.writeFile(reportPath, content: markdown)
        return (reportPath, markdown)
    }

    private func importPreviousCrashIfPresent(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        let name = payload["name"] ?? "Exception"
        let reason = payload["reason"] ?? ""
        let stack = payload["stack"] ?? ""
        record(.fatal, .app, "Previous session uncaught exception: \(name)", detail: "\(reason)\n\(stack)")
        try? FileManager.default.removeItem(at: url)
    }

    private func persist() {
        workspace.saveJSON(events, fileName: ringFile)
    }

    static func appVersionLabel() -> String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.0.2"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}
