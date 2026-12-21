import FocalCore
import SwiftUI

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Craft three-tier surface luminance ladder mandated by CHARTER.md §5.
public enum FocalSurfaceTier: Int, Sendable, Equatable, Hashable, CaseIterable {
    /// Base canvas background.
    case tier0 = 0
    /// Primary content card or list row surface.
    case tier1 = 1
    /// Elevated popover, active control, or focused chip surface.
    case tier2 = 2
}

/// Deterministic sRGB color value usable in both rendering and headless unit tests.
public struct FocalRGBAToken: Sendable, Equatable, Hashable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Creates a token from a 24-bit RGB hex integer (e.g. `0x161920`).
    public init(hex: UInt32, alpha: Double = 1.0) {
        self.red = Double((hex >> 16) & 0xFF) / 255.0
        self.green = Double((hex >> 8) & 0xFF) / 255.0
        self.blue = Double(hex & 0xFF) / 255.0
        self.alpha = alpha
    }

    /// Perceived relative luminance approximation (Rec. 709) in `[0, 1]`.
    public var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// Paired light/dark color token resolved dynamically by appearance.
public struct FocalAdaptiveColor: Sendable, Equatable, Hashable {
    public let light: FocalRGBAToken
    public let dark: FocalRGBAToken

    public init(light: FocalRGBAToken, dark: FocalRGBAToken) {
        self.light = light
        self.dark = dark
    }

    public func token(for scheme: ColorScheme) -> FocalRGBAToken {
        scheme == .dark ? dark : light
    }

    public var color: Color {
        #if os(macOS)
        let lightToken = light
        let darkToken = dark
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let t = isDark ? darkToken : lightToken
            return NSColor(srgbRed: t.red, green: t.green, blue: t.blue, alpha: t.alpha)
        })
        #elseif os(iOS)
        let lightToken = light
        let darkToken = dark
        return Color(uiColor: UIColor { traits in
            let t = traits.userInterfaceStyle == .dark ? darkToken : lightToken
            return UIColor(red: t.red, green: t.green, blue: t.blue, alpha: t.alpha)
        })
        #else
        return light.color
        #endif
    }
}

/// Centralized Craft & Morandi semantic color system for FocalDesign.
public enum FocalColorPalette: Sendable {
    // MARK: - Surface Tiers (Monotonic luminance: tier0 < tier1 < tier2 in both modes)
    public static let tier0Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xF1F2F5),
        dark: FocalRGBAToken(hex: 0x0F1115)
    )
    public static let tier1Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xF8F9FB),
        dark: FocalRGBAToken(hex: 0x161920)
    )
    public static let tier2Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xFFFFFF),
        dark: FocalRGBAToken(hex: 0x1E222B)
    )

    // MARK: - Optical Hairlines & Text
    public static let topHairline = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xFFFFFF, alpha: 0.72),
        dark: FocalRGBAToken(hex: 0xFFFFFF, alpha: 0.14)
    )
    public static let subtleBorder = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x0F172A, alpha: 0.08),
        dark: FocalRGBAToken(hex: 0xFFFFFF, alpha: 0.06)
    )
    public static let primaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x14171F),
        dark: FocalRGBAToken(hex: 0xECEFF4)
    )
    public static let secondaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x525866),
        dark: FocalRGBAToken(hex: 0xA0A7B4)
    )
    public static let tertiaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x858B98),
        dark: FocalRGBAToken(hex: 0x6B7280)
    )

    // MARK: - Five-State Semantic Colors
    public static let statusTodo = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x6B7280),
        dark: FocalRGBAToken(hex: 0x9CA3AF)
    )
    public static let statusDoing = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x3B6EA5),
        dark: FocalRGBAToken(hex: 0x6698D4)
    )
    public static let statusBlocked = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xC05A4D),
        dark: FocalRGBAToken(hex: 0xE27B6E)
    )
    public static let statusDone = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x3D7A62),
        dark: FocalRGBAToken(hex: 0x63AE90)
    )
    public static let statusCanceled = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x8A8F99),
        dark: FocalRGBAToken(hex: 0x6E737D)
    )

    // MARK: - Priority Semantic Colors (!p0 ~ !p3)
    public static let priorityP0 = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xB94343),
        dark: FocalRGBAToken(hex: 0xE56B6B)
    )
    public static let priorityP1 = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xB8742B),
        dark: FocalRGBAToken(hex: 0xE09F52)
    )
    public static let priorityP2 = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x4B6C9B),
        dark: FocalRGBAToken(hex: 0x789CCE)
    )
    public static let priorityP3 = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x6E7480),
        dark: FocalRGBAToken(hex: 0x9AA1AE)
    )

    // MARK: - Privacy Fence & Default Tag Colors
    public static let privateFence = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x7B4F8C),
        dark: FocalRGBAToken(hex: 0xB887C9)
    )
    public static let localFence = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x8C6A3D),
        dark: FocalRGBAToken(hex: 0xD0A76C)
    )
    public static let neutralTag = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x4F5B6B),
        dark: FocalRGBAToken(hex: 0x94A3B8)
    )
    public static let accent = statusDoing

    // MARK: - Lookup Helpers
    public static func surfaceToken(for tier: FocalSurfaceTier) -> FocalAdaptiveColor {
        switch tier {
        case .tier0: return tier0Surface
        case .tier1: return tier1Surface
        case .tier2: return tier2Surface
        }
    }

    public static func surface(for tier: FocalSurfaceTier) -> Color {
        surfaceToken(for: tier).color
    }

    public static func surface(for tier: FocalSurfaceTier, scheme: ColorScheme) -> Color {
        surfaceToken(for: tier).token(for: scheme).color
    }

    public static func topHairlineColor(for scheme: ColorScheme) -> Color {
        topHairline.token(for: scheme).color
    }

    public static func subtleBorderColor(for scheme: ColorScheme) -> Color {
        subtleBorder.token(for: scheme).color
    }

    public static func statusToken(for status: TaskStatus) -> FocalAdaptiveColor {
        switch status {
        case .todo: return statusTodo
        case .doing: return statusDoing
        case .blocked: return statusBlocked
        case .done: return statusDone
        case .canceled: return statusCanceled
        }
    }

    public static func statusColor(for status: TaskStatus) -> Color {
        statusToken(for: status).color
    }

    public static func priorityToken(for priority: Priority) -> FocalAdaptiveColor {
        switch priority {
        case .p0: return priorityP0
        case .p1: return priorityP1
        case .p2: return priorityP2
        case .p3: return priorityP3
        }
    }

    public static func priorityColor(for priority: Priority) -> Color {
        priorityToken(for: priority).color
    }

    /// Returns a dedicated privacy-fence color token for `#private` or `@local`, else nil.
    public static func privacyFenceToken(for rawTag: String) -> FocalAdaptiveColor? {
        switch rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "#private":
            return privateFence
        case "@local":
            return localFence
        default:
            return nil
        }
    }

    public static func tagToken(for rawTag: String) -> FocalAdaptiveColor {
        privacyFenceToken(for: rawTag) ?? neutralTag
    }

    public static func tagColor(for rawTag: String) -> Color {
        tagToken(for: rawTag).color
    }
}
