import CoreFoundation
import FocalCore
import FocalDesign

/// Shared cross-platform bootstrap entrypoint for M0 compilation verification.
public enum FocalSharedBootstrap: Sendable {
    public static let charterVersion = "v2.0-m0"
    public static let supportedStates: [TaskStatus] = TaskStatus.allCases
    public static let defaultCornerRadius = FocalSurfaceTokens.cardCornerRadius
}
