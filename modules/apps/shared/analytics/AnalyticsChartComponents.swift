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
    var onTap: (() -> Void)? = nil
    @State private var isHovered: Bool = false

    var body: some View {
        let card = SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if onTap != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent.opacity(isHovered ? 0.9 : 0.35))
                    }
                }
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
        .overlay(
            RoundedRectangle(cornerRadius: FocalSurfaceTokens.cardCornerRadius, style: .continuous)
                .strokeBorder(accent.opacity(onTap != nil && isHovered ? 0.45 : 0), lineWidth: 1.2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: FocalSurfaceTokens.cardCornerRadius, style: .continuous)
                .fill(accent.opacity(onTap != nil && isHovered ? 0.045 : 0))
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())

        if let onTap {
            Button(action: onTap) { card }
                .buttonStyle(AnalyticsInteractiveButtonStyle())
                .onHover { isHovered = $0 }
        } else {
            card
        }
    }
}

struct AnalyticsDistributionCard: View {
    let title: String
    let total: Int
    let rows: [AnalyticsBarRow]
    var onSelectRow: ((String) -> Void)? = nil

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: onSelectRow == nil ? 10 : 4) {
                Text(title)
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .padding(.bottom, onSelectRow == nil ? 0 : 4)
                ForEach(rows) { row in
                    let fraction = total > 0 ? CGFloat(row.count) / CGFloat(total) : 0
                    let percent = total > 0 ? Int((fraction * 100).rounded()) : 0
                    AnalyticsDistributionRowView(
                        row: row,
                        fraction: fraction,
                        percent: percent,
                        onTap: onSelectRow.map { handler in { handler(row.id) } }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

struct AnalyticsTrendChartCard: View {
    let title: String
    let points: [DailyCompletionPoint]
    var onSelectDate: ((String) -> Void)? = nil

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
                        let showLabel = index % labelStride == 0 || index == points.count - 1
                        AnalyticsTrendBarView(
                            point: point,
                            heightRatio: heightRatio,
                            showCountLabel: points.count <= 7 && point.completedCount > 0,
                            showDateLabel: showLabel,
                            onTap: onSelectDate.map { handler in { handler(point.date) } }
                        )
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
    var onSelectEstimated: (() -> Void)? = nil
    var onSelectActual: (() -> Void)? = nil
    var onSelectDoneToday: (() -> Void)? = nil

    var body: some View {
        let scale = max(1, max(estimatedMinutes, actualMinutes))
        let estRatio = CGFloat(estimatedMinutes) / CGFloat(scale)
        let actRatio = CGFloat(actualMinutes) / CGFloat(scale)
        let variance = actualMinutes - estimatedMinutes
        let varianceText = variance == 0
            ? "持平"
            : (variance > 0 ? "超出 \(FocalDurationFormatter.format(minutes: variance))" : "节余 \(FocalDurationFormatter.format(minutes: -variance))")

        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("预估 vs 实际叶子工时")
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Spacer()
                    Text(varianceText)
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(variance > 0 ? FocalColorPalette.statusBlocked.color : FocalColorPalette.statusDone.color)
                }
                AnalyticsEffortBarRowView(
                    label: "预估",
                    minutes: estimatedMinutes,
                    ratio: estRatio,
                    tint: FocalColorPalette.tertiaryText.color,
                    onTap: onSelectEstimated
                )
                AnalyticsEffortBarRowView(
                    label: "实际",
                    minutes: actualMinutes,
                    ratio: actRatio,
                    tint: FocalColorPalette.accent.color,
                    onTap: onSelectActual
                )
                Divider()
                AnalyticsEffortSummaryRowView(
                    label: "当日完成实际",
                    minutes: doneTodayActualMinutes,
                    onTap: onSelectDoneToday
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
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
