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
