import FocalVaultBridge
import Foundation
import MTableKernel
import SwiftUI

/// Read-only aggregate baseline variance snapshot for header summaries.
/// Zero AppKit/UIKit dependency so it compiles identically on macOS and iOS.
struct FocalBaselineSummarySnapshot: Equatable, Sendable {
    let baselineID: String
    let baselineTitle: String
    let delayedCount: Int
    let addedCount: Int
    let removedCount: Int
    let modifiedCount: Int

    var hasAnyChange: Bool {
        delayedCount > 0 || addedCount > 0 || removedCount > 0 || modifiedCount > 0
    }

    static func from(diff: FocalBaselineDiffResult) -> FocalBaselineSummarySnapshot {
        let primary = diff.primaryTableDiff
        let delayed = diff.rowBadges.values.filter(\.isDelayed).count
        let added = primary?.addedRowIDs.count ?? diff.rowBadges.values.filter { $0.scope == .added }.count
        let removed = primary?.removedRows.count ?? diff.rowBadges.values.filter { $0.scope == .removed }.count
        let modified = primary?.modifiedRows.count ?? diff.rowBadges.values.filter { $0.scope == .modified }.count
        return FocalBaselineSummarySnapshot(
            baselineID: diff.baselineID,
            baselineTitle: diff.baselineTitle,
            delayedCount: delayed,
            addedCount: added,
            removedCount: removed,
            modifiedCount: modified
        )
    }
}

/// Cross-platform read-only row variance badge shown inside `FocalRecordFormSheet`.
/// Displays schedule drift (e.g. `较基线延期 +2d`), effort delta, or row addition/removal tags.
struct FocalBaselineBadgeView: View {
    let badge: FocalBaselineRowBadge
    var baselineTitle: String? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let title = baselineTitle, !title.isEmpty {
                    pill(icon: "clock.arrow.circlepath", text: "基线：\(title)", tint: .secondary)
                }
                switch badge.scope {
                case .added:
                    pill(icon: "plus.circle.fill", text: "较基线新增", tint: .green)
                case .removed:
                    pill(icon: "minus.circle.fill", text: "较基线已移除", tint: .secondary)
                case .modified:
                    modifiedPills
                default:
                    EmptyView()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var modifiedPills: some View {
        if let delay = badge.delayLabel {
            let text = badge.isDelayed ? "较基线延期 \(delay)" : "较基线提前 \(delay)"
            pill(icon: badge.isDelayed ? "calendar.badge.exclamationmark" : "calendar.badge.checkmark", text: text, tint: badge.isDelayed ? .orange : .green)
        }
        if let effortText = formattedEffortText {
            let isOver = (badge.effortDeltaMinutes ?? 0) > 0
            pill(icon: "hourglass", text: "工时偏差 \(effortText)", tint: isOver ? .red : .blue)
        }
        if !badge.hasVariance {
            pill(icon: "pencil.circle.fill", text: "较基线有变更", tint: .orange)
        }
    }

    private var formattedEffortText: String? {
        switch (badge.effortHoursLabel, badge.effortPercentLabel) {
        case let (hrs?, pct?): return "\(hrs) (\(pct))"
        case let (hrs?, nil): return hrs
        case let (nil, pct?): return pct
        case (nil, nil): return nil
        }
    }

    private func pill(icon: String, text: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

/// Read-only baseline summary banner for iOS focus list headers.
struct FocalBaselineSummaryBannerView: View {
    let summary: FocalBaselineSummarySnapshot
    var availableBaselines: [BaselineRecord] = []
    var onSelectBaseline: ((String) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("基线对比 · \(summary.baselineTitle)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if availableBaselines.count > 1, let onSelectBaseline {
                    Menu("切换") {
                        ForEach(availableBaselines, id: \.id) { rec in
                            Button {
                                onSelectBaseline(rec.id)
                            } label: {
                                Label(rec.title, systemImage: rec.id == summary.baselineID ? "checkmark" : "clock")
                            }
                        }
                    }
                    .font(.caption2.weight(.medium))
                } else {
                    Text("只读")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !summary.hasAnyChange {
                        statCapsule("与基线一致", tint: .green)
                    } else {
                        if summary.delayedCount > 0 { statCapsule("延期 \(summary.delayedCount)", tint: .orange) }
                        if summary.modifiedCount > 0 { statCapsule("变更 \(summary.modifiedCount)", tint: .blue) }
                        if summary.addedCount > 0 { statCapsule("新增 +\(summary.addedCount)", tint: .green) }
                        if summary.removedCount > 0 { statCapsule("移除 -\(summary.removedCount)", tint: .secondary) }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func statCapsule(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
