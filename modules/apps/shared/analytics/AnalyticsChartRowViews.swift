import FocalCore
import FocalDesign
import SwiftUI

struct AnalyticsInteractiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct AnalyticsDistributionRowView: View {
    let row: AnalyticsBarRow
    let fraction: CGFloat
    let percent: Int
    let onTap: (() -> Void)?
    @State private var isHovered: Bool = false

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(row.label)
                    .font(FocalTypography.caption)
                    .foregroundStyle(isHovered ? FocalColorPalette.primaryText.color : FocalColorPalette.secondaryText.color)
                Spacer()
                Text("\(row.count) (\(percent)%)")
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                if onTap != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(row.tint.opacity(isHovered ? 0.9 : 0.28))
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(row.tint.opacity(isHovered ? 0.22 : 0.14))
                    Capsule().fill(row.tint).frame(width: max(0, geo.size.width * fraction))
                }
            }
            .frame(height: 6)
        }
        .padding(.horizontal, onTap == nil ? 0 : 6)
        .padding(.vertical, onTap == nil ? 0 : 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(row.tint.opacity(onTap != nil && isHovered ? 0.10 : 0))
        )
        .contentShape(Rectangle())

        if let onTap {
            Button(action: onTap) { content }
                .buttonStyle(AnalyticsInteractiveButtonStyle())
                .onHover { isHovered = $0 }
        } else {
            content
        }
    }
}

struct AnalyticsTrendBarView: View {
    let point: DailyCompletionPoint
    let heightRatio: CGFloat
    let showCountLabel: Bool
    let showDateLabel: Bool
    let onTap: (() -> Void)?
    @State private var isHovered: Bool = false

    var body: some View {
        let barColor: Color = {
            if point.completedCount > 0 {
                return isHovered ? FocalColorPalette.accent.color : FocalColorPalette.statusDone.color
            }
            return isHovered && onTap != nil
                ? FocalColorPalette.accent.color.opacity(0.45)
                : FocalColorPalette.subtleBorder.color
        }()

        let column = VStack(spacing: 4) {
            Spacer(minLength: 0)
            if showCountLabel {
                Text("\(point.completedCount)")
                    .font(FocalTypography.numericMicro)
                    .foregroundStyle(isHovered ? FocalColorPalette.primaryText.color : FocalColorPalette.secondaryText.color)
            }
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(barColor)
                .frame(height: max(point.completedCount > 0 ? 8 : 3, 72 * heightRatio))
            Text(showDateLabel ? String(point.date.suffix(5)) : "")
                .font(FocalTypography.numericMicro)
                .foregroundStyle(isHovered ? FocalColorPalette.primaryText.color : FocalColorPalette.tertiaryText.color)
                .lineLimit(1)
                .frame(height: 12)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(FocalColorPalette.accent.color.opacity(onTap != nil && isHovered ? 0.10 : 0))
        )
        .contentShape(Rectangle())
        #if os(macOS)
        .help("\(point.date)：完成 \(point.completedCount) 项，实际叶子工时 \(FocalDurationFormatter.format(minutes: point.actualLeafMinutes))\(onTap != nil ? "（点击筛选）" : "")")
        #endif

        if let onTap {
            Button(action: onTap) { column }
                .buttonStyle(AnalyticsInteractiveButtonStyle())
                .onHover { isHovered = $0 }
        } else {
            column
        }
    }
}

struct AnalyticsEffortBarRowView: View {
    let label: String
    let minutes: Int
    let ratio: CGFloat
    let tint: Color
    let onTap: (() -> Void)?
    @State private var isHovered: Bool = false

    var body: some View {
        let row = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label)
                    .font(FocalTypography.caption)
                    .foregroundStyle(isHovered ? FocalColorPalette.primaryText.color : FocalColorPalette.secondaryText.color)
                Spacer()
                Text(FocalDurationFormatter.format(minutes: minutes))
                    .font(FocalTypography.numericCaption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                if onTap != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint.opacity(isHovered ? 0.9 : 0.3))
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(isHovered ? 0.22 : 0.14))
                    Capsule().fill(tint).frame(width: max(0, geo.size.width * ratio))
                }
            }
            .frame(height: 8)
        }
        .padding(.horizontal, onTap == nil ? 0 : 6)
        .padding(.vertical, onTap == nil ? 0 : 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(tint.opacity(onTap != nil && isHovered ? 0.10 : 0))
        )
        .contentShape(Rectangle())

        if let onTap {
            Button(action: onTap) { row }
                .buttonStyle(AnalyticsInteractiveButtonStyle())
                .onHover { isHovered = $0 }
        } else {
            row
        }
    }
}

struct AnalyticsEffortSummaryRowView: View {
    let label: String
    let minutes: Int
    let onTap: (() -> Void)?
    @State private var isHovered: Bool = false

    var body: some View {
        let row = HStack(spacing: 4) {
            Text(label)
                .font(FocalTypography.caption)
                .foregroundStyle(isHovered ? FocalColorPalette.primaryText.color : FocalColorPalette.tertiaryText.color)
            Spacer()
            Text(FocalDurationFormatter.format(minutes: minutes))
                .font(FocalTypography.numericBody)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            if onTap != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(FocalColorPalette.accent.color.opacity(isHovered ? 0.9 : 0.3))
            }
        }
        .padding(.horizontal, onTap == nil ? 0 : 6)
        .padding(.vertical, onTap == nil ? 0 : 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(FocalColorPalette.accent.color.opacity(onTap != nil && isHovered ? 0.08 : 0))
        )
        .contentShape(Rectangle())

        if let onTap {
            Button(action: onTap) { row }
                .buttonStyle(AnalyticsInteractiveButtonStyle())
                .onHover { isHovered = $0 }
        } else {
            row
        }
    }
}
