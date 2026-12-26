import Foundation
import FocalCore

/// Native workspace analytics accessors for `SpaceSession`.
extension SpaceSession {
    /// Computes an immutable analytics snapshot off `@MainActor` from `SpaceTaskIndex` respecting `includePrivate`.
    public func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) async throws -> WorkspaceAnalyticsReport {
        try await store.queryAnalytics(includePrivate: includePrivate, referenceDate: referenceDate)
    }
}
