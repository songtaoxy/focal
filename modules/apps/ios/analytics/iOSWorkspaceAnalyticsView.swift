#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Portrait-first iOS analytics overview reusing shared cross-platform chart cards.
struct iOSWorkspaceAnalyticsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var trendWindowDays: Int = 7
    @State private var copiedLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerControls
            if let report = coordinator.analyticsReport {
                kpiGrid(report: report)
                trendSection(report: report)
                AnalyticsDistributionCard(
                    title: "5 态任务分布",
                    total: report.totalCount,
                    rows: AnalyticsRowBuilder.statusRows(report: report),
                    onSelectRow: { rowID in
                        if let status = TaskStatus(rawValue: rowID) {
                            applyDrilldown(.status(status, referenceDate: report.referenceDate))
                        }
                    }
                )
                AnalyticsDistributionCard(
                    title: "优先级分布",
                    total: report.totalCount,
                    rows: AnalyticsRowBuilder.priorityRows(report: report),
                    onSelectRow: { rowID in
                        if let bucket = report.priorityCounts.first(where: { $0.id == rowID }) {
                            applyDrilldown(.priority(bucket.priority, referenceDate: report.referenceDate))
                        }
                    }
                )
                AnalyticsEffortCard(
                    estimatedMinutes: report.estimatedLeafMinutes,
                    actualMinutes: report.actualLeafMinutes,
                    doneTodayActualMinutes: report.doneTodayLeafActualMinutes,
                    onSelectEstimated: { applyDrilldown(.hasEffort(referenceDate: report.referenceDate)) },
                    onSelectActual: { applyDrilldown(.hasEffort(referenceDate: report.referenceDate)) },
                    onSelectDoneToday: { applyDrilldown(.completedOn(report.referenceDate, referenceDate: report.referenceDate)) }
                )
                dailySnapshotCard(report: report)
                reportExportBar(report: report)
            } else {
                SurfaceCard(tier: .tier1, padding: 20) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在汇总工作区统计…")
                            .font(FocalTypography.body)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var headerControls: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("统计概览")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                if let report = coordinator.analyticsReport {
                    Text("\(report.referenceDate) · \(report.scannedFileCount) 文件 · \(report.includePrivate ? "含私密" : "不含私密")")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
            }
            Spacer()
            Button {
                FocalHaptics.playSelectionTick()
                Task { await coordinator.refreshAnalytics() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("刷新统计汇总")
        }
    }

    private func kpiGrid(report: WorkspaceAnalyticsReport) -> some View {
        let ratePercent = Int((report.completionRate * 100).rounded())
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]
        let ref = report.referenceDate
        return LazyVGrid(columns: columns, spacing: 10) {
            AnalyticsMetricCard(
                title: "叶子完成率",
                value: "\(ratePercent)%",
                subtitle: "叶子 \(report.doneLeafCount)/\(report.leafCount)",
                accent: FocalColorPalette.statusDone.color,
                onTap: { applyDrilldown(.completedLeaves(referenceDate: ref)) }
            )
            AnalyticsMetricCard(
                title: "总任务 / 叶子",
                value: "\(report.totalCount)",
                subtitle: "叶子 \(report.leafCount) · 今日完成 \(report.doneTodayCount)",
                accent: FocalColorPalette.accent.color,
                onTap: { applyDrilldown(.allTasks(referenceDate: ref)) }
            )
            AnalyticsMetricCard(
                title: "逾期 / 今日到期",
                value: "\(report.overdueCount) / \(report.dueTodayCount)",
                subtitle: "待关注共 \(report.dueOrOverdueCount) 项",
                accent: report.overdueCount > 0 ? FocalColorPalette.statusBlocked.color : FocalColorPalette.statusTodo.color,
                onTap: { applyDrilldown(.overdueOrDueToday(referenceDate: ref)) }
            )
            AnalyticsMetricCard(
                title: "叶子工时 (实/预)",
                value: FocalDurationFormatter.format(minutes: report.actualLeafMinutes),
                subtitle: "预估 \(FocalDurationFormatter.format(minutes: report.estimatedLeafMinutes))",
                accent: FocalColorPalette.priorityP1.color,
                onTap: { applyDrilldown(.hasEffort(referenceDate: ref)) }
            )
        }
    }

    private func trendSection(report: WorkspaceAnalyticsReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("趋势窗口", selection: $trendWindowDays) {
                Text("近 7 天").tag(7)
                Text("近 30 天").tag(30)
            }
            .pickerStyle(.segmented)
            AnalyticsTrendChartCard(
                title: trendWindowDays == 7 ? "近 7 天完成趋势" : "近 30 天完成趋势",
                points: trendWindowDays == 7 ? report.trend7Days : report.trend30Days,
                onSelectDate: { date in
                    applyDrilldown(.completedOn(date, referenceDate: report.referenceDate))
                }
            )
        }
    }

    private func dailySnapshotCard(report: WorkspaceAnalyticsReport) -> some View {
        let ref = report.referenceDate
        return SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("当日快照")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .padding(.bottom, 4)
                snapshotLine("当日完成", count: report.doneTodayCount, color: FocalColorPalette.statusDone.color) { applyDrilldown(.completedOn(ref, referenceDate: ref)) }
                snapshotLine("进行中 [-]", count: report.count(for: .doing), color: FocalColorPalette.statusDoing.color) { applyDrilldown(.status(.doing, referenceDate: ref)) }
                snapshotLine("阻塞 [!]", count: report.count(for: .blocked), color: FocalColorPalette.statusBlocked.color) { applyDrilldown(.status(.blocked, referenceDate: ref)) }
                snapshotLine("到期 / 逾期", count: report.dueOrOverdueCount, color: FocalColorPalette.priorityP1.color) { applyDrilldown(.overdueOrDueToday(referenceDate: ref)) }
                snapshotLine("当日取消 [~]", count: report.canceledTodayCount, color: FocalColorPalette.statusCanceled.color) { applyDrilldown(.canceledToday(referenceDate: ref)) }
            }
        }
    }

    private func reportExportBar(report: WorkspaceAnalyticsReport) -> some View {
        HStack(spacing: 10) {
            Button {
                FocalHaptics.play(.softImpact)
                copyReport(report.markdownDailyReport(), label: "已复制日报")
            } label: {
                Label(copiedLabel == "已复制日报" ? "已复制日报" : "复制日报", systemImage: "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                FocalHaptics.play(.softImpact)
                copyReport(report.markdownWeeklyReport(), label: "已复制周报")
            } label: {
                Label(copiedLabel == "已复制周报" ? "已复制周报" : "复制周报", systemImage: "calendar")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private func snapshotLine(_ label: String, count: Int, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Text("\(count)")
                    .font(FocalTypography.numericBody)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color.opacity(0.65))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func applyDrilldown(_ filter: AnalyticsDrilldownFilter) {
        FocalHaptics.playSelectionTick()
        Task { await coordinator.applyAnalyticsDrilldown(filter) }
    }

    private func copyReport(_ markdown: String, label: String) {
        AnalyticsPasteboard.copy(markdown)
        copiedLabel = label
        FocalHaptics.play(.statusDone)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if copiedLabel == label { copiedLabel = nil }
        }
    }
}
#endif
