import Foundation
import FocalCore

/// Analytics dashboard state selection and refresh helpers for `AppCoordinator`.
extension AppCoordinator {
    /// Switches the main detail area to the native analytics overview and refreshes stats.
    public func selectAnalytics() async {
        isAnalyticsSelected = true
        isClipVaultSelected = false
        selectedProjectPath = nil
        selectedViewSpec = nil
        clearSearch()
        await refreshAnalytics()
    }

    /// Recomputes `analyticsReport` from the active session respecting `includePrivate`.
    public func refreshAnalytics(referenceDate: String? = nil) async {
        guard let session = activeSession else {
            analyticsReport = nil
            return
        }
        do {
            analyticsReport = try await session.queryAnalytics(
                includePrivate: includePrivate,
                referenceDate: referenceDate
            )
        } catch {
            presentError(error)
        }
    }
}
