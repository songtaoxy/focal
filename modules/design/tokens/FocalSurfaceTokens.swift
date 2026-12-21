import SwiftUI

/// Craft three-tier surface contrast and continuous-curvature geometry tokens.
public enum FocalSurfaceTokens: Sendable {
    public static let cardCornerRadius: CGFloat = 12
    public static let pillCornerRadius: CGFloat = 6
    public static let darkTopHairlineWidth: CGFloat = 0.5
}

/// Interruptible spring motion vocabulary mandated by CHARTER.md §5.
public enum FocalSprings: Sendable {
    public static let snappy = Animation.spring(response: 0.24, dampingFraction: 0.86)
    public static let fluid = Animation.spring(response: 0.34, dampingFraction: 0.84)
    public static let gentle = Animation.spring(response: 0.46, dampingFraction: 0.90)
}
