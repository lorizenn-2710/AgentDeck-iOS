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

    /// Visible in Files → AgentDeck → Diagnostics. Crash logs and exported ZIPs
    /// live here so a user can retrieve them even if the app cannot launch.
    let diagnosticsDirectory: URL
    private let metricReporter = MetricKitReporter()
    private var metricPayloadCount = 0

    var signalCrashURL: URL { diagnosticsDirectory.appendingPathComponent("signal-crash.log") }
    var metricsDirectoryURL: URL { diagnosticsDirectory.appendingPathComponent("metrics", isDirectory: true) }

    init(workspace: WorkspaceStore) {
        self.workspace = workspace
        self.diagnosticsDirectory = workspace.rootURL.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: metricsDirectoryURL, withIntermediateDirectories: true)
        if let saved = workspace.loadJSON([DiagnosticEvent].self, fileName: ringFile) {
            events = saved
        }
        let crashURL = workspace.filesRootURL.appendingPathComponent(crashFile)
        importPreviousCrashIfPresent(at: crashURL)
        // Import before installing the handler: the handler keeps an fd to this
        // file, and deleting it afterwards would send later writes to a removed
        // inode instead of the file the user exports.
        importPreviousSignalCrash()
        CrashReporter.install(directory: diagnosticsDirectory)
        CrashBreadcrumbStorage.installHandler(at: crashURL)
        metricReporter.store = self
        metricReporter.start()
    }

    // MARK: - Crash evidence

    private func importPreviousSignalCrash() {
        guard let raw = try? String(contentsOf: signalCrashURL, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let clipped = String(raw.prefix(24_000))
        let header = clipped.components(separatedBy: .newlines).first(where: { $0.hasPrefix("signal=") })
            ?? "fatal signal"
        record(.fatal, .app, "Phiên trước bị dừng đột ngột (\(header))", detail: clipped)
        try? FileManager.default.removeItem(at: signalCrashURL)
    }

    func ingestMetricDiagnostics(_ payloads: [Data]) {
        guard !payloads.isEmpty else { return }
        let stamp = Self.fileStamp(Date())
        var summaries: [String] = []
        for (index, data) in payloads.enumerated() {
            let name = "metric-\(stamp)-\(index).json"
            try? data.write(to: metricsDirectoryURL.appendingPathComponent(name), options: .atomic)
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let counts = ["crashDiagnostics", "hangDiagnostics", "cpuExceptionDiagnostics",
                              "diskWriteExceptionDiagnostics", "appLaunchDiagnostics"].compactMap { key -> String? in
                    guard let items = object[key] as? [Any], !items.isEmpty else { return nil }
                    return "\(key)=\(items.count)"
                }
                if !counts.isEmpty { summaries.append(counts.joined(separator: " ")) }
            }
        }
        let detail = summaries.isEmpty
            ? "Đã lưu \(payloads.count) payload MetricKit trong thư mục metrics."
            : summaries.joined(separator: "\n")
        record(.fatal, .app, "MetricKit báo cáo sự cố (\(payloads.count) payload)", detail: detail)
    }

    func noteMetricPayloadCount(_ count: Int) {
        metricPayloadCount += count
    }

    // MARK: - Export

    /// Builds a ZIP with the event ring, a Markdown fix report, raw crash logs
    /// and MetricKit payloads. The returned URL can be shared to Files.
    func exportDiagnosticsZip() throws -> URL {
        let stamp = Self.fileStamp(Date())
        var entries: [ZipArchive.Entry] = []
        let now = Date()

        let telemetry = deviceTelemetry()
        if let data = try? JSONSerialization.data(withJSONObject: telemetry, options: [.prettyPrinted, .sortedKeys]) {
            entries.append(.init(path: "telemetry.json", data: data, modified: now))
        }
        if let data = try? JSONEncoder.agentDeck.encode(events) {
            entries.append(.init(path: "diagnostics.json", data: data, modified: now))
        }
        let report = generateFixReport(tests: [])
        entries.append(.init(path: "fix-report.md", data: Data(report.markdown.utf8), modified: now))

        if let crash = try? Data(contentsOf: signalCrashURL), !crash.isEmpty {
            entries.append(.init(path: "crash/signal-crash.log", data: crash, modified: now))
        }
        let legacyCrash = workspace.filesRootURL.appendingPathComponent(crashFile)
        if let data = try? Data(contentsOf: legacyCrash), !data.isEmpty {
            entries.append(.init(path: "crash/uncaught-exception.json", data: data, modified: now))
        }
        if let metricFiles = try? FileManager.default.contentsOfDirectory(
            at: metricsDirectoryURL, includingPropertiesForKeys: [.contentModificationDateKey]
        ) {
            for file in metricFiles where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file), data.count <= 4_000_000 else { continue }
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
                entries.append(.init(path: "metrics/\(file.lastPathComponent)", data: data, modified: date))
            }
        }

        let archive = try ZipArchive.build(entries: entries)
        guard archive.count <= 25_000_000 else { throw ZipArchive.ArchiveError.writeFailed }
        let target = diagnosticsDirectory.appendingPathComponent("AgentDeck-diagnostics-\(stamp).zip")
        try archive.write(to: target, options: .atomic)
        record(.info, .app, "Đã xuất nhật ký chẩn đoán", detail: target.lastPathComponent)
        return target
    }

    private static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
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
        let clippedDetail = SecretRedactor.redact(String(detail.prefix(6_000)))
        let event = DiagnosticEvent(
            severity: severity,
            subsystem: subsystem,
            summary: SecretRedactor.redact(String(summary.prefix(300))),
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
                let mark = item.skipped ? "SKIP" : (item.passed ? "PASS" : "FAIL")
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
