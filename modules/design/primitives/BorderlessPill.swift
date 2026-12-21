import FocalCore
import SwiftUI

/// Borderless, geometrically centered micro-capsule for task status, priority, and inline tags.
public struct BorderlessPill: View {
    @Environment(\.colorScheme) private var colorScheme

    public let text: String
    public let systemImage: String?
    public let tint: Color
    public let isMonospacedNumeric: Bool
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat

    public init(
        text: String,
        systemImage: String? = nil,
        tint: Color,
        isMonospacedNumeric: Bool = false,
        horizontalPadding: CGFloat = 7,
        verticalPadding: CGFloat = 3
    ) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
        self.isMonospacedNumeric = isMonospacedNumeric
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
        let fillOpacity = colorScheme == .dark ? 0.18 : 0.12

        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(isMonospacedNumeric ? FocalTypography.numericMicro : FocalTypography.pillLabel)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .frame(minHeight: 20, alignment: .center)
        .background(shape.fill(tint.opacity(fillOpacity)))
        .clipShape(shape)
        .accessibilityElement(children: .combine)
    }

    public static func status(_ status: TaskStatus) -> BorderlessPill {
        BorderlessPill(
            text: status.rawValue,
            systemImage: TaskStatusGlyphSpec.symbolName(for: status),
            tint: FocalColorPalette.statusColor(for: status)
        )
    }

    public static func priority(_ priority: Priority) -> BorderlessPill {
        BorderlessPill(
            text: priority.dslToken,
            tint: FocalColorPalette.priorityColor(for: priority),
            isMonospacedNumeric: true
        )
    }

    public static func tag(_ rawTag: String) -> BorderlessPill {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPrivacyFence = FocalColorPalette.privacyFenceToken(for: trimmed) != nil
        return BorderlessPill(
            text: trimmed,
            systemImage: isPrivacyFence ? "lock.fill" : nil,
            tint: FocalColorPalette.tagColor(for: trimmed)
        )
    }
}
