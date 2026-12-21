import SwiftUI

/// Parametric font scale metadata for verification and layout math.
public struct FocalTextStyleMetric: Sendable, Equatable, Hashable {
    public let name: String
    public let pointSize: CGFloat
    public let isMonospacedDigits: Bool

    public init(name: String, pointSize: CGFloat, isMonospacedDigits: Bool = false) {
        self.name = name
        self.pointSize = pointSize
        self.isMonospacedDigits = isMonospacedDigits
    }
}

/// Global typography hierarchy enforcing `.monospacedDigit()` on all numeric columns.
public enum FocalTypography: Sendable {
    public static let titleMetric = FocalTextStyleMetric(name: "title", pointSize: 18)
    public static let sectionHeaderMetric = FocalTextStyleMetric(name: "sectionHeader", pointSize: 13)
    public static let bodyMetric = FocalTextStyleMetric(name: "body", pointSize: 14)
    public static let captionMetric = FocalTextStyleMetric(name: "caption", pointSize: 12)
    public static let pillLabelMetric = FocalTextStyleMetric(name: "pillLabel", pointSize: 11)

    public static let numericLargeMetric = FocalTextStyleMetric(
        name: "numericLarge",
        pointSize: 18,
        isMonospacedDigits: true
    )
    public static let numericBodyMetric = FocalTextStyleMetric(
        name: "numericBody",
        pointSize: 13,
        isMonospacedDigits: true
    )
    public static let numericCaptionMetric = FocalTextStyleMetric(
        name: "numericCaption",
        pointSize: 11,
        isMonospacedDigits: true
    )
    public static let numericMicroMetric = FocalTextStyleMetric(
        name: "numericMicro",
        pointSize: 10,
        isMonospacedDigits: true
    )

    public static let numericMetrics: [FocalTextStyleMetric] = [
        numericLargeMetric,
        numericBodyMetric,
        numericCaptionMetric,
        numericMicroMetric,
    ]

    // MARK: - Editorial Fonts
    public static let title: Font = .system(size: titleMetric.pointSize, weight: .semibold, design: .default)
    public static let sectionHeader: Font = .system(size: sectionHeaderMetric.pointSize, weight: .semibold, design: .default)
    public static let body: Font = .system(size: bodyMetric.pointSize, weight: .regular, design: .default)
    public static let bodyMedium: Font = .system(size: bodyMetric.pointSize, weight: .medium, design: .default)
    public static let caption: Font = .system(size: captionMetric.pointSize, weight: .regular, design: .default)
    public static let pillLabel: Font = .system(size: pillLabelMetric.pointSize, weight: .medium, design: .default)

    // MARK: - Numeric Monospaced-Digit Fonts (anti-jitter columns)
    public static let numericLarge: Font = .system(size: numericLargeMetric.pointSize, weight: .semibold, design: .default)
        .monospacedDigit()
    public static let numericBody: Font = .system(size: numericBodyMetric.pointSize, weight: .medium, design: .default)
        .monospacedDigit()
    public static let numericCaption: Font = .system(size: numericCaptionMetric.pointSize, weight: .medium, design: .default)
        .monospacedDigit()
    public static let numericMicro: Font = .system(size: numericMicroMetric.pointSize, weight: .semibold, design: .default)
        .monospacedDigit()

    // MARK: - Code / Stable Anchor Font
    public static let monoAnchor: Font = .system(size: 11, weight: .regular, design: .monospaced)
}

/// Deterministic compact duration formatting for effort rollup displays.
public enum FocalDurationFormatter: Sendable {
    public static func format(minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let remainder = clamped % 60
        if hours == 0 {
            return "\(remainder)m"
        }
        if remainder == 0 {
            return "\(hours)h"
        }
        return "\(hours)h \(remainder)m"
    }
}

public extension View {
    /// Applies Focal monospaced-digit styling for flicker-free numeric columns.
    func focalMonospacedNumeric(_ font: Font = FocalTypography.numericBody) -> some View {
        self.font(font).monospacedDigit()
    }
}
