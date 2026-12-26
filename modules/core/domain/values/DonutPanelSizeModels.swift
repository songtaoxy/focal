import Foundation

/// Pure value size in points for the floating Donut panel.
public struct DonutPanelSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var formattedSummary: String {
        "\(Int(width.rounded())) × \(Int(height.rounded())) pt"
    }
}

/// Pure value origin point in screen coordinates (bottom-left origin on macOS).
public struct DonutPanelPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Pure value rectangle representing a screen's usable visible frame.
public struct DonutPanelRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var size: DonutPanelSize { DonutPanelSize(width: width, height: height) }
}

/// Single source of truth for Donut floating panel sizing bounds, clamping, and screen positioning.
public enum DonutPanelSizeBounds {
    public static let minWidth: Double = 340
    public static let minHeight: Double = 420
    public static let maxWidth: Double = 1600
    public static let maxHeight: Double = 1200
    public static let defaultWidth: Double = 420
    public static let defaultHeight: Double = 620
    public static let defaultSize = DonutPanelSize(width: defaultWidth, height: defaultHeight)

    public static let minPercent: Double = 20
    public static let maxPercent: Double = 100
    public static let defaultWidthPercent: Double = 30
    public static let defaultHeightPercent: Double = 65

    public static let tolerance: Double = 2.0
    public static let defaultMargin: Double = 20.0

    public static func clampWidth(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWidth }
        return min(max(value.rounded(), minWidth), maxWidth)
    }

    public static func clampHeight(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHeight }
        return min(max(value.rounded(), minHeight), maxHeight)
    }

    public static func clampPercent(_ value: Double) -> Double {
        guard value.isFinite else { return minPercent }
        return min(max(value.rounded(), minPercent), maxPercent)
    }

    public static func clampSize(_ size: DonutPanelSize) -> DonutPanelSize {
        DonutPanelSize(width: clampWidth(size.width), height: clampHeight(size.height))
    }

    public static func matches(_ lhs: DonutPanelSize, _ rhs: DonutPanelSize, tolerance: Double = tolerance) -> Bool {
        abs(lhs.width - rhs.width) <= tolerance && abs(lhs.height - rhs.height) <= tolerance
    }

    public static func resolvedSize(
        widthPercent: Double,
        heightPercent: Double,
        screenSize: DonutPanelSize
    ) -> DonutPanelSize {
        let safeW = screenSize.width.isFinite && screenSize.width > 0 ? screenSize.width : 1440
        let safeH = screenSize.height.isFinite && screenSize.height > 0 ? screenSize.height : 900
        let wp = clampPercent(widthPercent) / 100.0
        let hp = clampPercent(heightPercent) / 100.0
        return clampSize(DonutPanelSize(width: safeW * wp, height: safeH * hp))
    }

    public static func clampedOrigin(
        for origin: DonutPanelPoint,
        size: DonutPanelSize,
        visibleFrame: DonutPanelRect,
        margin: Double = defaultMargin
    ) -> DonutPanelPoint {
        let safeMarginX = max(0, min(margin, (visibleFrame.width - size.width) / 2))
        let safeMarginY = max(0, min(margin, (visibleFrame.height - size.height) / 2))
        let minAllowedX = visibleFrame.minX + safeMarginX
        let maxAllowedX = max(minAllowedX, visibleFrame.maxX - size.width - safeMarginX)
        let minAllowedY = visibleFrame.minY + safeMarginY
        let maxAllowedY = max(minAllowedY, visibleFrame.maxY - size.height - safeMarginY)
        let targetX = origin.x.isFinite ? origin.x : visibleFrame.midX - size.width / 2
        let targetY = origin.y.isFinite ? origin.y : visibleFrame.midY - size.height / 2
        return DonutPanelPoint(
            x: min(max(targetX, minAllowedX), maxAllowedX),
            y: min(max(targetY, minAllowedY), maxAllowedY)
        )
    }

    /// Initial position near the bottom-right edge of the active screen, clamped inside `visibleFrame`.
    public static func defaultOrigin(
        size: DonutPanelSize,
        visibleFrame: DonutPanelRect,
        margin: Double = defaultMargin
    ) -> DonutPanelPoint {
        let raw = DonutPanelPoint(
            x: visibleFrame.maxX - size.width - margin,
            y: visibleFrame.minY + margin + 40
        )
        return clampedOrigin(for: raw, size: size, visibleFrame: visibleFrame, margin: margin)
    }

    /// Preserves the panel center point when switching size programmatically and clamps inside `visibleFrame`.
    public static func recenteredOrigin(
        from currentFrame: DonutPanelRect,
        newSize: DonutPanelSize,
        visibleFrame: DonutPanelRect,
        margin: Double = 8
    ) -> DonutPanelPoint {
        let raw = DonutPanelPoint(
            x: currentFrame.midX - newSize.width / 2,
            y: currentFrame.midY - newSize.height / 2
        )
        return clampedOrigin(for: raw, size: newSize, visibleFrame: visibleFrame, margin: margin)
    }
}

/// Three creation modes for saving a quick Donut panel size preset.
public enum DonutPanelPresetCreationMode: String, CaseIterable, Identifiable, Sendable {
    case explicit
    case current
    case screenPercent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .explicit: return "具体宽高"
        case .current: return "当前尺寸"
        case .screenPercent: return "屏幕比例"
        }
    }
}

/// Quick size preset supporting fixed dimensions or dynamic screen-percentage sizing.
public struct DonutPanelSizePreset: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var width: Double
    public var height: Double
    public var isBuiltIn: Bool
    public var widthPercent: Double?
    public var heightPercent: Double?

    public init(
        id: String,
        name: String,
        width: Double,
        height: Double,
        isBuiltIn: Bool = false,
        widthPercent: Double? = nil,
        heightPercent: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.width = DonutPanelSizeBounds.clampWidth(width)
        self.height = DonutPanelSizeBounds.clampHeight(height)
        self.isBuiltIn = isBuiltIn
        self.widthPercent = widthPercent.map(DonutPanelSizeBounds.clampPercent)
        self.heightPercent = heightPercent.map(DonutPanelSizeBounds.clampPercent)
    }

    public var isPercentageBased: Bool {
        widthPercent != nil && heightPercent != nil
    }

    public func resolvedSize(screenSize: DonutPanelSize) -> DonutPanelSize {
        if let wp = widthPercent, let hp = heightPercent {
            return DonutPanelSizeBounds.resolvedSize(widthPercent: wp, heightPercent: hp, screenSize: screenSize)
        }
        return DonutPanelSizeBounds.clampSize(DonutPanelSize(width: width, height: height))
    }

    public func summary(screenSize: DonutPanelSize?) -> String {
        if let wp = widthPercent, let hp = heightPercent {
            let base = "屏幕 \(Int(wp.rounded()))% × \(Int(hp.rounded()))%"
            if let screenSize {
                return "\(base)（\(resolvedSize(screenSize: screenSize).formattedSummary)）"
            }
            return base
        }
        return DonutPanelSizeBounds.clampSize(DonutPanelSize(width: width, height: height)).formattedSummary
    }

    public static let builtInPresets: [DonutPanelSizePreset] = [
        DonutPanelSizePreset(id: "builtin.compact", name: "紧凑", width: 360, height: 500, isBuiltIn: true),
        DonutPanelSizePreset(id: "builtin.standard", name: "标准", width: 420, height: 620, isBuiltIn: true),
        DonutPanelSizePreset(id: "builtin.wide", name: "宽幅", width: 560, height: 720, isBuiltIn: true),
        DonutPanelSizePreset(id: "builtin.large", name: "大屏", width: 760, height: 820, isBuiltIn: true),
    ]
}

/// Pure value state machine for titlebar double-click round-trip resizing between default and last custom size.
public struct DonutPanelSizeToggleState: Equatable, Sendable {
    public private(set) var lastCustomSize: DonutPanelSize?

    public init(lastCustomSize: DonutPanelSize? = nil) {
        self.lastCustomSize = lastCustomSize.map(DonutPanelSizeBounds.clampSize)
    }

    public mutating func recordManualResize(to size: DonutPanelSize, defaultSize: DonutPanelSize) {
        let clamped = DonutPanelSizeBounds.clampSize(size)
        let clampedDefault = DonutPanelSizeBounds.clampSize(defaultSize)
        guard !DonutPanelSizeBounds.matches(clamped, clampedDefault) else { return }
        lastCustomSize = clamped
    }

    public mutating func toggleTarget(currentSize: DonutPanelSize, defaultSize: DonutPanelSize) -> DonutPanelSize? {
        let clampedCurrent = DonutPanelSizeBounds.clampSize(currentSize)
        let clampedDefault = DonutPanelSizeBounds.clampSize(defaultSize)
        if !DonutPanelSizeBounds.matches(clampedCurrent, clampedDefault) {
            lastCustomSize = clampedCurrent
            return clampedDefault
        }
        guard let last = lastCustomSize, !DonutPanelSizeBounds.matches(last, clampedDefault) else {
            return nil
        }
        return last
    }

    public mutating func reset() {
        lastCustomSize = nil
    }
}
