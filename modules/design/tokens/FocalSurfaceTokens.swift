import FocalCore
import SwiftUI

/// Craft three-tier surface contrast and continuous-curvature geometry tokens.
public enum FocalSurfaceTokens: Sendable {
    public static let cardCornerRadius: CGFloat = 12
    public static let pillCornerRadius: CGFloat = 6
    public static let barCornerRadius: CGFloat = 4
    public static let darkTopHairlineWidth: CGFloat = 0.5
}

/// Parametric definition of an interruptible spring animation.
public struct FocalSpringSpec: Sendable, Equatable, Hashable {
    public let name: String
    public let response: Double
    public let dampingFraction: Double

    public init(name: String, response: Double, dampingFraction: Double) {
        self.name = name
        self.response = response
        self.dampingFraction = dampingFraction
    }

    public var animation: Animation {
        Animation.spring(response: response, dampingFraction: dampingFraction)
    }
}

/// Interruptible spring motion vocabulary mandated by CHARTER.md §5.
/// Linear transitions are intentionally excluded.
public enum FocalSprings: Sendable {
    public static let snappySpec = FocalSpringSpec(
        name: "snappy",
        response: 0.24,
        dampingFraction: 0.86
    )
    public static let fluidSpec = FocalSpringSpec(
        name: "fluid",
        response: 0.34,
        dampingFraction: 0.84
    )
    public static let gentleSpec = FocalSpringSpec(
        name: "gentle",
        response: 0.46,
        dampingFraction: 0.90
    )

    public static let allSpecs: [FocalSpringSpec] = [snappySpec, fluidSpec, gentleSpec]

    public static let snappy = snappySpec.animation
    public static let fluid = fluidSpec.animation
    public static let gentle = gentleSpec.animation
}

/// Selectable theme preset for FocalDesign color resolution.
public enum FocalThemePreset: String, Sendable, Equatable, Hashable, CaseIterable, Codable, Identifiable {
    case `default` = "default"
    case bingwu = "bingwu"

    public static let defaultPreset: FocalThemePreset = .default

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "默认"
        case .bingwu: return "冰雾"
        }
    }
}

/// Bingwu ("冰雾") cool-mist theme color tokens.
public enum FocalBingwuPalette: Sendable {
    public static let tier0Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xEBF1FA),
        dark: FocalRGBAToken(hex: 0x0D1420)
    )
    public static let tier1Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xF7FAFE),
        dark: FocalRGBAToken(hex: 0x141E2E)
    )
    public static let tier2Surface = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xFFFFFF),
        dark: FocalRGBAToken(hex: 0x1C2A3F)
    )
    public static let subtleBorder = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0xC4D4E8),
        dark: FocalRGBAToken(hex: 0x314561)
    )
    public static let primaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x14243C),
        dark: FocalRGBAToken(hex: 0xE8F0FA)
    )
    public static let secondaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x5E7088),
        dark: FocalRGBAToken(hex: 0x9FB1C8)
    )
    public static let tertiaryText = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x8597AF),
        dark: FocalRGBAToken(hex: 0x6E829C)
    )
    public static let statusDoing = FocalAdaptiveColor(
        light: FocalRGBAToken(hex: 0x2E7CF6),
        dark: FocalRGBAToken(hex: 0x5B9BFF)
    )
    public static let accent = statusDoing
}

public extension FocalColorPalette {
    static func surfaceToken(for tier: FocalSurfaceTier, preset: FocalThemePreset) -> FocalAdaptiveColor {
        switch preset {
        case .default:
            return surfaceToken(for: tier)
        case .bingwu:
            switch tier {
            case .tier0: return FocalBingwuPalette.tier0Surface
            case .tier1: return FocalBingwuPalette.tier1Surface
            case .tier2: return FocalBingwuPalette.tier2Surface
            }
        }
    }

    static func surface(for tier: FocalSurfaceTier, preset: FocalThemePreset) -> Color {
        surfaceToken(for: tier, preset: preset).color
    }

    static func surface(for tier: FocalSurfaceTier, scheme: ColorScheme, preset: FocalThemePreset) -> Color {
        surfaceToken(for: tier, preset: preset).token(for: scheme).color
    }

    static func subtleBorderToken(for preset: FocalThemePreset) -> FocalAdaptiveColor {
        preset == .bingwu ? FocalBingwuPalette.subtleBorder : subtleBorder
    }

    static func subtleBorderColor(for scheme: ColorScheme, preset: FocalThemePreset) -> Color {
        subtleBorderToken(for: preset).token(for: scheme).color
    }

    static func primaryTextToken(for preset: FocalThemePreset) -> FocalAdaptiveColor {
        preset == .bingwu ? FocalBingwuPalette.primaryText : primaryText
    }

    static func secondaryTextToken(for preset: FocalThemePreset) -> FocalAdaptiveColor {
        preset == .bingwu ? FocalBingwuPalette.secondaryText : secondaryText
    }

    static func tertiaryTextToken(for preset: FocalThemePreset) -> FocalAdaptiveColor {
        preset == .bingwu ? FocalBingwuPalette.tertiaryText : tertiaryText
    }

    static func accentToken(for preset: FocalThemePreset) -> FocalAdaptiveColor {
        preset == .bingwu ? FocalBingwuPalette.accent : accent
    }

    static func statusToken(for status: TaskStatus, preset: FocalThemePreset) -> FocalAdaptiveColor {
        if preset == .bingwu && status == .doing {
            return FocalBingwuPalette.statusDoing
        }
        return statusToken(for: status)
    }

    static func statusColor(for status: TaskStatus, preset: FocalThemePreset) -> Color {
        statusToken(for: status, preset: preset).color
    }
}
