#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

/// Sidebar entry navigating to the workspace analytics overview dashboard.
struct AnalyticsSidebarRow: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isSelected = coordinator.isAnalyticsSelected
        Button {
            Task { await coordinator.selectAnalytics() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text("统计概览")
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                Spacer()
                if let overdue = coordinator.analyticsReport?.overdueCount, overdue > 0 {
                    Text("\(overdue)")
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.statusBlocked.color)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Pure SwiftUI workspace analytics dashboard covering KPIs, distributions, trends, effort, and reports.
struct WorkspaceAnalyticsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var trendWindowDays: Int = 7
    @State private var copiedLabel: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerRow
                if let report = coordinator.analyticsReport {
                    kpiGrid(report: report)
                    distributionRow(report: report)
                    AnalyticsTrendChartCard(
                        title: trendWindowDays == 7 ? "近 7 天完成趋势" : "近 30 天完成趋势",
                        points: trendWindowDays == 7 ? report.trend7Days : report.trend30Days
                    )
                    effortAndDailyRow(report: report)
                } else {
                    SurfaceCard(tier: .tier1, padding: 20) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在汇总工作区统计…")
                                .font(FocalTypography.body)
                                .foregroundStyle(FocalColorPalette.secondaryText.color)
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("统计概览")
                    .font(FocalTypography.title)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                if let report = coordinator.analyticsReport {
                    Text("基准日期 \(report.referenceDate) · \(report.scannedFileCount) 个文件 · \(report.includePrivate ? "含 #private" : "不含 #private")")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
            }
            Spacer()
            Picker("趋势窗口", selection: $trendWindowDays) {
                Text("近 7 天").tag(7)
                Text("近 30 天").tag(30)
            }
            .pickerStyle(.segmented)
            .frame(width: 148)

            if let report = coordinator.analyticsReport {
                Button {
                    copyToPasteboard(report.markdownDailyReport(), label: "已复制日报")
                } label: {
                    Label(copiedLabel == "已复制日报" ? "已复制日报" : "复制日报", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    copyToPasteboard(report.markdownWeeklyReport(), label: "已复制周报")
                } label: {
                    Label(copiedLabel == "已复制周报" ? "已复制周报" : "复制周报", systemImage: "calendar")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                Task { await coordinator.refreshAnalytics() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("刷新统计汇总")
        }
    }

    private func kpiGrid(report: WorkspaceAnalyticsReport) -> some View {
        let ratePercent = Int((report.completionRate * 100).rounded())
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
        return LazyVGrid(columns: columns, spacing: 12) {
            AnalyticsMetricCard(
                title: "叶子完成率",
                value: "\(ratePercent)%",
                subtitle: "叶子 \(report.doneLeafCount)/\(report.leafCount)",
                accent: FocalColorPalette.statusDone.color
            )
            AnalyticsMetricCard(
                title: "总任务 / 叶子",
                value: "\(report.totalCount)",
                subtitle: "叶子任务 \(report.leafCount) · 今日完成 \(report.doneTodayCount)",
                accent: FocalColorPalette.accent.color
            )
            AnalyticsMetricCard(
                title: "逾期 / 今日到期",
                value: "\(report.overdueCount) / \(report.dueTodayCount)",
                subtitle: "待关注共 \(report.dueOrOverdueCount) 项",
                accent: report.overdueCount > 0 ? FocalColorPalette.statusBlocked.color : FocalColorPalette.statusTodo.color
            )
            AnalyticsMetricCard(
                title: "叶子工时 (实/预)",
                value: FocalDurationFormatter.format(minutes: report.actualLeafMinutes),
                subtitle: "预估 \(FocalDurationFormatter.format(minutes: report.estimatedLeafMinutes))",
                accent: FocalColorPalette.priorityP1.color
            )
        }
    }

    private func distributionRow(report: WorkspaceAnalyticsReport) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AnalyticsDistributionCard(
                title: "5 态任务分布",
                total: report.totalCount,
                rows: statusRows(report: report)
            )
            AnalyticsDistributionCard(
                title: "优先级分布",
                total: report.totalCount,
                rows: priorityRows(report: report)
            )
        }
    }

    private func effortAndDailyRow(report: WorkspaceAnalyticsReport) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AnalyticsEffortCard(
                estimatedMinutes: report.estimatedLeafMinutes,
                actualMinutes: report.actualLeafMinutes,
                doneTodayActualMinutes: report.doneTodayLeafActualMinutes
            )
            SurfaceCard(tier: .tier1, padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("当日快照")
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    snapshotLine("当日完成", count: report.doneTodayCount, color: FocalColorPalette.statusDone.color)
                    snapshotLine("进行中 [-]", count: report.count(for: .doing), color: FocalColorPalette.statusDoing.color)
                    snapshotLine("阻塞 [!]", count: report.count(for: .blocked), color: FocalColorPalette.statusBlocked.color)
                    snapshotLine("到期 / 逾期", count: report.dueOrOverdueCount, color: FocalColorPalette.priorityP1.color)
                    snapshotLine("当日取消 [~]", count: report.canceledTodayCount, color: FocalColorPalette.statusCanceled.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func snapshotLine(_ label: String, count: Int, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            Spacer()
            Text("\(count)").font(FocalTypography.numericBody).foregroundStyle(FocalColorPalette.primaryText.color)
        }
    }

    private func statusRows(report: WorkspaceAnalyticsReport) -> [AnalyticsBarRow] {
        let names: [(TaskStatus, String)] = [
            (.todo, "待办 [ ]"),
            (.doing, "进行中 [-]"),
            (.blocked, "阻塞 [!]"),
            (.done, "已完成 [x]"),
            (.canceled, "已取消 [~]"),
        ]
        return names.map { status, label in
            AnalyticsBarRow(id: status.rawValue, label: label, count: report.count(for: status), tint: FocalColorPalette.statusColor(for: status))
        }
    }

    private func priorityRows(report: WorkspaceAnalyticsReport) -> [AnalyticsBarRow] {
        report.priorityCounts.map { bucket in
            let label = bucket.priority.map { $0.dslToken.uppercased() } ?? "无优先级"
            let tint = bucket.priority.map { FocalColorPalette.priorityToken(for: $0).color } ?? FocalColorPalette.tertiaryText.color
            return AnalyticsBarRow(id: bucket.id, label: label, count: bucket.totalCount, tint: tint)
        }
    }

    private func copyToPasteboard(_ markdown: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
        copiedLabel = label
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if copiedLabel == label { copiedLabel = nil }
        }
    }
}
#endif
