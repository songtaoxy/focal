import SwiftUI

/// Monospaced-digit leaf effort rollup summary bar with fluid spring progress updates.
public struct LeafRollupBar: View {
    @Environment(\.colorScheme) private var colorScheme

    public let estimatedMinutes: Int
    public let actualMinutes: Int
    public let completedCount: Int
    public let totalCount: Int
    public let label: String?
    public let weightedProgressPercent: Int?

    public init(
        estimatedMinutes: Int,
        actualMinutes: Int,
        completedCount: Int = 0,
        totalCount: Int = 0,
        label: String? = nil,
        weightedProgressPercent: Int? = nil
    ) {
        self.estimatedMinutes = max(0, estimatedMinutes)
        self.actualMinutes = max(0, actualMinutes)
        self.completedCount = max(0, completedCount)
        self.totalCount = max(0, totalCount)
        self.label = label
        self.weightedProgressPercent = weightedProgressPercent.map { min(100, max(0, $0)) }
    }

    /// Clamped progress ratio in `[0, 1]`; returns `0` when estimated effort is zero.
    public nonisolated static func progressRatio(actual: Int, estimated: Int) -> Double {
        guard estimated > 0 else { return 0 }
        let ratio = Double(max(0, actual)) / Double(estimated)
        return min(1.0, max(0.0, ratio))
    }

    public var isOverEstimate: Bool {
        estimatedMinutes > 0 && actualMinutes > estimatedMinutes
    }

    public var body: some View {
        let ratio = estimatedMinutes > 0
            ? Self.progressRatio(actual: actualMinutes, estimated: estimatedMinutes)
            : Double(weightedProgressPercent ?? 0) / 100.0
        let barTint = isOverEstimate
            ? FocalColorPalette.statusBlocked.color
            : ((estimatedMinutes == 0 && (weightedProgressPercent ?? 0) >= 100)
                ? FocalColorPalette.statusDone.color
                : FocalColorPalette.statusDoing.color)
        let trackShape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.barCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let label, !label.isEmpty {
                    Text(label)
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }

                Spacer(minLength: 4)

                if let weighted = weightedProgressPercent {
                    let pillTint = weighted >= 100
                        ? FocalColorPalette.statusDone.color
                        : (weighted > 0 ? FocalColorPalette.statusDoing.color : FocalColorPalette.secondaryText.color)
                    BorderlessPill(
                        text: "加权 \(weighted)%",
                        tint: pillTint,
                        isMonospacedNumeric: true,
                        horizontalPadding: 6,
                        verticalPadding: 2
                    )
                }

                if totalCount > 0 {
                    Text("\(min(completedCount, totalCount))/\(totalCount)")
                        .focalMonospacedNumeric(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }

                Text(
                    "\(FocalDurationFormatter.format(minutes: actualMinutes)) / \(FocalDurationFormatter.format(minutes: estimatedMinutes))"
                )
                .focalMonospacedNumeric(FocalTypography.numericCaption)
                .foregroundStyle(isOverEstimate ? barTint : FocalColorPalette.primaryText.color)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    trackShape
                        .fill(FocalColorPalette.subtleBorderColor(for: colorScheme))
                    trackShape
                        .fill(barTint)
                        .frame(width: max(0, proxy.size.width * ratio))
                        .animation(FocalSprings.fluid, value: ratio)
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}
