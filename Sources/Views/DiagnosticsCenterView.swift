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
    @State private var archiveURL: URL?
    @State private var exportError: String?

    private var filteredEvents: [DiagnosticEvent] {
        diagnostics.recentEvents(severity: severityFilter, limit: 150)
    }

    var body: some View {
        List {
            telemetrySection
            selfTestSection
            exportSection
            eventsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Chẩn đoán & Tự kiểm tra")
        .alert("Không xuất được nhật ký", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) {
            Button("Đóng") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Chạy tất cả bài test", systemImage: "checkmark.shield") {
                        Task { _ = await selfTester.runAll() }
                    }
                    Button("Chép báo cáo sửa lỗi cho AI", systemImage: "doc.on.doc") {
                        exportAndCopyReport()
                    }
                    Button("Gửi cho Trợ lý AI tự sửa", systemImage: "sparkles") {
                        askAgentToDiagnose()
                    }
                    Divider()
                    Button("Xóa nhật ký lỗi", systemImage: "trash", role: .destructive) {
                        diagnostics.clear()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(appearance.accent)
                }
                .accessibilityLabel("Tùy chọn chẩn đoán")
            }
        }
    }

    private var telemetrySection: some View {
        let info = diagnostics.deviceTelemetry()
        return Section("Thông số thiết bị & Ứng dụng") {
            LabeledContent("Phiên bản", value: info["appVersion"] ?? "-")
            LabeledContent("Hệ điều hành", value: "\(info["osVersion"] ?? "-") (\(info["deviceModel"] ?? "-"))")
            LabeledContent("RAM · Nhiệt độ", value: "\(info["residentMemory"] ?? "-") · \(info["thermalState"] ?? "-")")
            LabeledContent("Dung lượng trống", value: info["freeDisk"] ?? "-")
            LabeledContent("Lỗi / Crash", value: "\(diagnostics.errorCount) / \(diagnostics.events.count)")
                .foregroundStyle(diagnostics.errorCount > 0 ? appearance.danger : appearance.accent)
        }
    }

    private var selfTestSection: some View {
        Section("Bộ tự kiểm tra theo từng tầng") {
            HStack {
                Button {
                    Task { _ = await selfTester.runAll() }
                } label: {
                    Label(selfTester.isRunning ? "Đang chạy kiểm tra…" : "Chạy tất cả bài test", systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .disabled(selfTester.isRunning)

                Spacer()

                Button("Chép Báo cáo") {
                    exportAndCopyReport()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.info)
            }

            if copiedFeedback {
                Text("Đã chép báo cáo vào clipboard" + (reportPath.map { " và lưu tại \($0)" } ?? ""))
                    .font(.caption2.monospaced())
                    .foregroundStyle(appearance.accent)
            }

            ForEach(selfTester.lastResults) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.skipped ? "minus.circle.fill" : (item.passed ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                        .foregroundStyle(item.skipped ? Color.secondary : (item.passed ? appearance.accent : appearance.danger))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(item.name).font(.caption.weight(.semibold))
                            if item.skipped {
                                Text("BỎ QUA")
                                    .font(.caption2.monospaced().bold())
                                    .foregroundStyle(.secondary)
                            }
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
    }

    private var exportSection: some View {
        Section("Nhật ký lỗi & Crash") {
            Button {
                exportArchive()
            } label: {
                Label("Xuất nhật ký lỗi (.zip)", systemImage: "doc.zipper")
                    .font(.subheadline.weight(.semibold))
            }

            if let archiveURL {
                ShareLink(item: archiveURL) {
                    Label("Chia sẻ tệp ZIP vừa tạo", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.info)
                }
            }

            Text("Gồm sự kiện chẩn đoán, báo cáo Markdown, crash log tín hiệu, ngoại lệ chưa bắt và payload MetricKit. Tệp nằm trong AgentDeck/Diagnostics và mở được bằng Files.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var eventsSection: some View {
        Section {
            Picker("Lọc", selection: $severityFilter) {
                Text("Tất cả").tag(DiagnosticSeverity?.none)
                ForEach(DiagnosticSeverity.allCases) { sev in
                    Text(sev.rawValue.uppercased()).tag(DiagnosticSeverity?.some(sev))
                }
            }
            .pickerStyle(.segmented)

            if filteredEvents.isEmpty {
                Text("Chưa có lỗi nào được ghi lại.")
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
                            .foregroundStyle(.primary)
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
            Text("Nhật ký Lỗi, Crash & Web Console (\(filteredEvents.count))")
        }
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

    private func exportArchive() {
        do {
            archiveURL = try diagnostics.exportDiagnosticsZip()
            exportError = nil
        } catch {
            archiveURL = nil
            exportError = error.localizedDescription
        }
    }

    private func askAgentToDiagnose() {
        let report = diagnostics.generateFixReport(tests: selfTester.lastResults)
        container.addToAgentDraft("""
        Hãy phân tích báo cáo chẩn đoán & tự kiểm tra dưới đây, kiểm tra lại các tệp liên quan trong Workspace và đề xuất cách sửa chi tiết:

        \(String(report.markdown.prefix(3_500)))
        """)
    }
}
