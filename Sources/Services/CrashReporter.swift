import Foundation
import MetricKit
import os

/// Native crash evidence collected without third-party SDKs:
/// - fatal signals (SIGSEGV/SIGABRT/...) captured by the C shim, which writes a
///   backtrace using only async-signal-safe calls;
/// - MetricKit diagnostic payloads (crashes, hangs, CPU/disk exceptions) that
///   iOS delivers on the next launches.
enum CrashReporter {
    static func install(directory: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let logURL = directory.appendingPathComponent("signal-crash.log")
        // Keep the previous file bounded; DiagnosticsStore imports it first.
        if let attributes = try? fm.attributesOfItem(atPath: logURL.path),
           let size = attributes[.size] as? NSNumber, size.intValue > 262_144 {
            try? fm.removeItem(at: logURL)
        }
        ADInstallCrashHandler(logURL.path)
    }
}

/// Receives MetricKit payloads. iOS calls these methods on a background queue,
/// so the payloads are handed to DiagnosticsStore on the main actor.
final class MetricKitReporter: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    weak var store: DiagnosticsStore?

    func start() {
        MXMetricManager.shared.add(self)
    }

    func stop() {
        MXMetricManager.shared.remove(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let encoded = payloads.map { $0.jsonRepresentation() }
        Task { @MainActor [weak self] in
            self?.store?.ingestMetricDiagnostics(encoded)
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        // Metrics are not crash evidence; only keep a compact count for the report.
        guard !payloads.isEmpty else { return }
        let count = payloads.count
        Task { @MainActor [weak self] in
            self?.store?.noteMetricPayloadCount(count)
        }
    }
}
