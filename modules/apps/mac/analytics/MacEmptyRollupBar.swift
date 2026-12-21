#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Lightweight SwiftUI rollup summary footer kept visible even when the active task view is empty.
struct MacEmptyRollupBar: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let rollup = coordinator.snapshot?.totalRollup ?? coordinator.analyticsReport?.rollupSummary
        let isSearch = coordinator.searchResults != nil
        let searchCount = coordinator.searchResults?.count ?? 0
        let leafCount = rollup?.leafCount ?? 0
        let doneLeaf = rollup?.doneLeafCount ?? 0
        let ratio = leafCount > 0 ? CGFloat(doneLeaf) / CGFloat(leafCount) : 0
        let percent = Int((ratio * 100).rounded())

        VStack(spacing: 0) {
            Rectangle()
                .fill(FocalColorPalette.subtleBorderColor(for: colorScheme))
                .frame(height: FocalSurfaceTokens.darkTopHairlineWidth)
            HStack(spacing: 14) {
                if isSearch {
                    Text("搜索命中 \(searchCount) 条")
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                } else {
                    Text("叶子完成 \(doneLeaf)/\(leafCount) (\(percent)%)")
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                }
                Spacer()
                if let overdue = coordinator.analyticsReport?.overdueCount, overdue > 0, !isSearch {
                    Text("逾期 \(overdue)")
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.statusBlocked.color)
                }
                Text("预估 \(isSearch ? "—" : FocalDurationFormatter.format(minutes: rollup?.estimatedMinutesSum ?? 0))")
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Text("实际 \(isSearch ? "—" : FocalDurationFormatter.format(minutes: rollup?.actualMinutesSum ?? 0))")
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.accent.color)
                Text(isSearch ? "FTS" : "总计 \(rollup?.totalCount ?? 0)")
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .padding(.horizontal, 14)
            .frame(height: SmartGridRollupFooter.defaultHeight)
            .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        }
    }
}
#endif
