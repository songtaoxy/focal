import Foundation

/// Pure Markdown formatter aligned with `tools/bridge/export_daily_report.py`.
public enum WorkspaceAnalyticsFormatter: Sendable {
    /// Renders a daily Markdown report matching the Python bridge contract.
    public static func renderDailyMarkdown(for report: WorkspaceAnalyticsReport) -> String {
        var lines: [String] = [
            "# Focal 日报 (\(report.referenceDate))",
            "",
            "- 扫描文件：\(report.scannedFileCount) | 任务总数：\(report.totalCount)（叶子：\(report.leafCount)）",
            "- 当日完成：\(report.doneTodayCount) | 进行中：\(report.count(for: .doing)) | 阻塞：\(report.count(for: .blocked)) | 到期/逾期：\(report.dueOrOverdueCount) | 当日取消：\(report.canceledTodayCount)",
            "- 预估总计：\(report.estimatedLeafMinutes)m | 实际总计：\(report.actualLeafMinutes)m | 当日完成实际：\(report.doneTodayLeafActualMinutes)m",
            "",
        ]

        let sections: [(heading: String, items: [AnalyticsTaskSummary])] = [
            ("## 当日完成", report.doneTodayTasks),
            ("## 进行中 [-]", report.doingTasks),
            ("## 阻塞 [!]", report.blockedTasks),
            ("## 到期 / 逾期", report.dueOrOverdueTasks),
            ("## 当日取消 [~]", report.canceledTodayTasks),
        ]

        for section in sections {
            lines.append(section.heading)
            if section.items.isEmpty {
                lines.append("- 无")
            } else {
                for item in section.items {
                    lines.append(formatTaskLine(item))
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// Renders a concise 7-day Markdown weekly report with effort rollup and trend breakdown.
    public static func renderWeeklyMarkdown(for report: WorkspaceAnalyticsReport) -> String {
        let periodStart = report.trend7Days.first?.date ?? report.referenceDate
        let periodEnd = report.trend7Days.last?.date ?? report.referenceDate
        let weeklyCompleted = report.trend7Days.reduce(0) { $0 + $1.completedCount }
        let weeklyActual = report.trend7Days.reduce(0) { $0 + $1.actualLeafMinutes }
        let percent = Int((report.completionRate * 100).rounded())

        var lines: [String] = [
            "# Focal 周报 (\(periodStart) ~ \(periodEnd))",
            "",
            "- 扫描文件：\(report.scannedFileCount) | 范围：\(report.includePrivate ? "含 #private" : "不含 #private")",
            "- 叶子完成率：\(report.doneLeafCount)/\(report.leafCount) (\(percent)%) | 任务总数：\(report.totalCount)",
            "- 近 7 天完成：\(weeklyCompleted) 项 | 近 7 天实际叶子工时：\(weeklyActual)m",
            "- 预估总计：\(report.estimatedLeafMinutes)m | 实际总计：\(report.actualLeafMinutes)m | 逾期：\(report.overdueCount) | 今日到期：\(report.dueTodayCount)",
            "",
            "## 状态分布",
        ]

        for status in TaskStatus.allCases {
            lines.append("- \(status.dslToken) \(status.rawValue)：\(report.count(for: status))")
        }

        lines.append("")
        lines.append("## 优先级分布")
        for bucket in report.priorityCounts {
            lines.append("- \(bucket.label)：\(bucket.totalCount)（叶子 \(bucket.doneLeafCount)/\(bucket.leafCount)）")
        }

        lines.append("")
        lines.append("## 近 7 天完成趋势")
        for point in report.trend7Days {
            lines.append("- \(point.date)：完成 \(point.completedCount) 项 | 实际 \(point.actualLeafMinutes)m")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func formatTaskLine(_ item: AnalyticsTaskSummary) -> String {
        var bits: [String] = ["- \(item.title)"]
        if let priority = item.priority {
            bits.append(priority.dslToken)
        }
        if item.isPrivate {
            bits.append("#private")
        }
        if item.actualMinutes != 0 {
            bits.append("act:\(item.actualMinutes)m")
        }
        if item.estimatedMinutes != 0 {
            bits.append("est:\(item.estimatedMinutes)m")
        }
        if let due = item.due, !due.isEmpty {
            bits.append("due:\(due)")
        }
        bits.append("^\(item.anchorID.rawValue)")
        bits.append("(\(item.projectPath):\(item.lineNumber))")
        return bits.joined(separator: " ")
    }
}
