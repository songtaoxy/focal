import FocalCore
import FocalDesign
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct AnalyticsBarRow: Identifiable {
    let id: String
    let label: String
    let count: Int
    let tint: Color
}

enum AnalyticsPasteboard {
    static func copy(_ markdown: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = markdown
        #endif
    }
}

struct AnalyticsMetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let accent: Color

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subtitle)
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct AnalyticsDistributionCard: View {
    let title: String
    let total: Int
    let rows: [AnalyticsBarRow]

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                ForEach(rows) { row in
                    let fraction = total > 0 ? CGFloat(row.count) / CGFloat(total) : 0
                    let percent = total > 0 ? Int((fraction * 100).rounded()) : 0
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(row.label)
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.secondaryText.color)
                            Spacer()
                            Text("\(row.count) (\(percent)%)")
                                .font(FocalTypography.numericCaption)
                                .foregroundStyle(FocalColorPalette.primaryText.color)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(row.tint.opacity(0.14))
                                Capsule().fill(row.tint).frame(width: max(0, geo.size.width * fraction))
                            }
                        }
                        .frame(height: 6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct AnalyticsTrendChartCard: View {
    let title: String
    let points: [DailyCompletionPoint]

    var body: some View {
        let maxCount = max(1, points.map(\.completedCount).max() ?? 1)
        let totalCompleted = points.reduce(0) { $0 + $1.completedCount }
        let totalActual = points.reduce(0) { $0 + $1.actualLeafMinutes }
        let labelStride = points.count <= 7 ? 1 : 5

        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Spacer()
                    Text("完成 \(totalCompleted) 项 · 实际 \(FocalDurationFormatter.format(minutes: totalActual))")
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                HStack(alignment: .bottom, spacing: points.count <= 7 ? 10 : 4) {
                    ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                        let heightRatio = CGFloat(point.completedCount) / CGFloat(maxCount)
                        VStack(spacing: 4) {
                            Spacer(minLength: 0)
                            if points.count <= 7 && point.completedCount > 0 {
                                Text("\(point.completedCount)")
                                    .font(FocalTypography.numericMicro)
                                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                            }
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(
                                    point.completedCount > 0
                                        ? FocalColorPalette.statusDone.color
                                        : FocalColorPalette.subtleBorder.color
                                )
                                .frame(height: max(point.completedCount > 0 ? 8 : 3, 72 * heightRatio))
                            Text(index % labelStride == 0 || index == points.count - 1 ? String(point.date.suffix(5)) : "")
                                .font(FocalTypography.numericMicro)
                                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                                .lineLimit(1)
                                .frame(height: 12)
                        }
                        .frame(maxWidth: .infinity)
                        #if os(macOS)
                        .help("\(point.date)：完成 \(point.completedCount) 项，实际叶子工时 \(FocalDurationFormatter.format(minutes: point.actualLeafMinutes))")
                        #endif
                    }
                }
                .frame(height: 108)
            }
        }
    }
}

struct AnalyticsEffortCard: View {
    let estimatedMinutes: Int
    let actualMinutes: Int
    let doneTodayActualMinutes: Int

    var body: some View {
        let scale = max(1, max(estimatedMinutes, actualMinutes))
        let estRatio = CGFloat(estimatedMinutes) / CGFloat(scale)
        let actRatio = CGFloat(actualMinutes) / CGFloat(scale)
        let variance = actualMinutes - estimatedMinutes
        let varianceText = variance == 0
            ? "持平"
            : (variance > 0 ? "超出 \(FocalDurationFormatter.format(minutes: variance))" : "节余 \(FocalDurationFormatter.format(minutes: -variance))")

        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("预估 vs 实际叶子工时")
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Spacer()
                    Text(varianceText)
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(variance > 0 ? FocalColorPalette.statusBlocked.color : FocalColorPalette.statusDone.color)
                }
                effortRow(label: "预估", minutes: estimatedMinutes, ratio: estRatio, tint: FocalColorPalette.tertiaryText.color)
                effortRow(label: "实际", minutes: actualMinutes, ratio: actRatio, tint: FocalColorPalette.accent.color)
                Divider()
                HStack {
                    Text("当日完成实际")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    Spacer()
                    Text(FocalDurationFormatter.format(minutes: doneTodayActualMinutes))
                        .font(FocalTypography.numericBody)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func effortRow(label: String, minutes: Int, ratio: CGFloat, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Text(FocalDurationFormatter.format(minutes: minutes))
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.14))
                    Capsule().fill(tint).frame(width: max(0, geo.size.width * ratio))
                }
            }
            .frame(height: 8)
        }
    }
}

enum AnalyticsRowBuilder {
    static func statusRows(report: WorkspaceAnalyticsReport) -> [AnalyticsBarRow] {
        let names: [(TaskStatus, String)] = [
            (.todo, "待办 [ ]"),
            (.doing, "进行中 [-]"),
            (.blocked, "阻塞 [!]"),
            (.done, "已完成 [x]"),
            (.canceled, "已取消 [~]"),
        ]
        return names.map { status, label in
            AnalyticsBarRow(
                id: status.rawValue,
                label: label,
                count: report.count(for: status),
                tint: FocalColorPalette.statusColor(for: status)
            )
        }
    }

    static func priorityRows(report: WorkspaceAnalyticsReport) -> [AnalyticsBarRow] {
        report.priorityCounts.map { bucket in
            let label = bucket.priority.map { $0.dslToken.uppercased() } ?? "无优先级"
            let tint = bucket.priority.map { FocalColorPalette.priorityToken(for: $0).color } ?? FocalColorPalette.tertiaryText.color
            return AnalyticsBarRow(id: bucket.id, label: label, count: bucket.totalCount, tint: tint)
        }
    }
}
