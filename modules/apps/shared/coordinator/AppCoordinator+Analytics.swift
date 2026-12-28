import Foundation
import FocalCore

/// Analytics dashboard state selection and refresh helpers for `AppCoordinator`.
extension AppCoordinator {
    /// Switches the main detail area to the native analytics overview and refreshes stats.
    public func selectAnalytics() async {
        isAnalyticsSelected = true
        activeAnalyticsFilter = nil
        isClipVaultSelected = false
        selectedProjectPath = nil
        selectedViewSpec = nil
        clearSearch()
        await refreshAnalytics()
    }

    /// Leaves the analytics overview and activates a drilldown filter for the task list/grid.
    public func applyAnalyticsDrilldown(_ filter: AnalyticsDrilldownFilter) async {
        activeAnalyticsFilter = filter
        isAnalyticsSelected = false
        isClipVaultSelected = false
        selectedProjectPath = nil
        clearSearch()
        await refreshActiveView()
    }

    /// Clears the active analytics drilldown filter without switching views.
    public func clearAnalyticsDrilldown() {
        activeAnalyticsFilter = nil
    }

    /// Clears the active drilldown filter and returns to the analytics overview.
    public func returnToAnalytics() async {
        await selectAnalytics()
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
