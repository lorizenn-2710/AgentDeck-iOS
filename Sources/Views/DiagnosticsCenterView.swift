import SwiftUI
import UIKit

struct DiagnosticsCenterView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var diagnostics: DiagnosticsStore
    @EnvironmentObject private var selfTester: SelfTestRunner
    private let appearance = DeckAppearance()

    @State private var severityFilter: DiagnosticSeverity? = nil
    @State private var copiedFeedback = false
    @State private var reportPath: String?

    private var filteredEvents: [DiagnosticEvent] {
        diagnostics.recentEvents(severity: severityFilter, limit: 150)
    }

    var body: some View {
        List {
            telemetrySection
            selfTestSection
            eventsSection
        }
        .scrollContentBackground(.hidden)
        .background(appearance.background)
        .navigationTitle("Diagnostics & Self-Test")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Run All Self-Tests", systemImage: "checkmark.shield") {
                        Task { _ = await selfTester.runAll() }
                    }
                    Button("Copy Fix Report for AI", systemImage: "doc.on.doc") {
                        exportAndCopyReport()
                    }
                    Button("Ask Active Agent to Diagnose", systemImage: "sparkles") {
                        askAgentToDiagnose()
                    }
                    Divider()
                    Button("Clear Diagnostic Logs", systemImage: "trash", role: .destructive) {
                        diagnostics.clear()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(appearance.accent)
                }
            }
        }
    }

    private var telemetrySection: some View {
        let info = diagnostics.deviceTelemetry()
        return Section("Live Device & App Telemetry") {
            LabeledContent("Version", value: info["appVersion"] ?? "-")
            LabeledContent("OS / Device", value: "\(info["osVersion"] ?? "-") (\(info["deviceModel"] ?? "-"))")
            LabeledContent("Memory · Thermal", value: "\(info["residentMemory"] ?? "-") · \(info["thermalState"] ?? "-")")
            LabeledContent("Free Storage", value: info["freeDisk"] ?? "-")
            LabeledContent("Errors / Fatals", value: "\(diagnostics.errorCount) / \(diagnostics.events.count)")
                .foregroundStyle(diagnostics.errorCount > 0 ? appearance.danger : appearance.accent)
        }
        .listRowBackground(appearance.panel)
    }

    private var selfTestSection: some View {
        Section("On-Device Subsystem Self-Test Suite") {
            HStack {
                Button {
                    Task { _ = await selfTester.runAll() }
                } label: {
                    Label(selfTester.isRunning ? "Running Self-Tests…" : "Run All 10 Self-Tests", systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(selfTester.isRunning)

                Spacer()

                Button("Copy Fix Report") {
                    exportAndCopyReport()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.info)
            }

            if copiedFeedback {
                Text("Copied Fix Report to clipboard" + (reportPath.map { " and saved \($0)" } ?? ""))
                    .font(.caption2.monospaced())
                    .foregroundStyle(appearance.accent)
            }

            ForEach(selfTester.lastResults) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(item.passed ? appearance.accent : appearance.danger)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(item.name).font(.caption.weight(.semibold))
                            Spacer()
                            Text("\(item.durationMs) ms")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Text(item.detail)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
            }
        }
        .listRowBackground(appearance.panel)
    }

    private var eventsSection: some View {
        Section {
            Picker("Filter", selection: $severityFilter) {
                Text("All").tag(DiagnosticSeverity?.none)
                ForEach(DiagnosticSeverity.allCases) { sev in
                    Text(sev.rawValue.uppercased()).tag(DiagnosticSeverity?.some(sev))
                }
            }
            .pickerStyle(.segmented)

            if filteredEvents.isEmpty {
                Text("No diagnostic events match filter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredEvents) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.severity.rawValue.uppercased())
                                .font(.caption2.monospaced().bold())
                                .foregroundStyle(color(for: item.severity))
                            Text(item.subsystem.rawValue)
                                .font(.caption2.monospaced())
                                .foregroundStyle(appearance.info)
                            Spacer()
                            Text(item.timestamp.formatted(date: .omitted, time: .standard))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Text(item.summary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.text)
                        if !item.detail.isEmpty {
                            Text(item.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: {
            Text("Unified Error, Crash & Console Stream (\(filteredEvents.count))")
        }
        .listRowBackground(appearance.panel)
    }

    private func color(for severity: DiagnosticSeverity) -> Color {
        switch severity {
        case .fatal, .error: return appearance.danger
        case .warning: return appearance.warning
        case .info: return appearance.accent
        }
    }

    private func exportAndCopyReport() {
        let report = diagnostics.generateFixReport(tests: selfTester.lastResults)
        UIPasteboard.general.string = report.markdown
        reportPath = report.path
        copiedFeedback = true
    }

    private func askAgentToDiagnose() {
        let report = diagnostics.generateFixReport(tests: selfTester.lastResults)
        container.addToAgentDraft("""
        Analyze this on-device Diagnostic & Self-Test Fix Report, verify any failing modules in Workspace, and propose exact code fixes:

        \(String(report.markdown.prefix(3_500)))
        """)
    }
}
