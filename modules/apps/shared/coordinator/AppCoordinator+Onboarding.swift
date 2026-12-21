import Foundation
import FocalCore

/// Workspace initialization and view-configuration recovery helpers for `AppCoordinator`.
extension AppCoordinator {
    /// Idempotently creates missing `views/*.json` presets and `inbox.md`, refreshes views, and reindexes.
    public func initializeWorkspace() async {
        guard let session = activeSession else { return }
        isLoading = true
        errorBannerMessage = nil
        do {
            let result = try await session.initializeWorkspace()
            viewPresets = result.viewSpecs
            viewLoadIssues = result.viewIssues
            selectedViewSpec = resolvePreferredView(from: result.viewSpecs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    /// Reloads `views/*.json` presets and reindexes markdown files without creating missing files.
    public func reloadWorkspaceConfiguration() async {
        guard let session = activeSession else { return }
        isLoading = true
        errorBannerMessage = nil
        do {
            let result = try await session.reloadViewsAndIndex()
            viewPresets = result.viewSpecs
            viewLoadIssues = result.viewIssues
            selectedViewSpec = resolvePreferredView(from: result.viewSpecs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }
}
