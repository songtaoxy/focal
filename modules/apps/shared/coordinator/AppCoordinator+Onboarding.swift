import Foundation
import FocalCore

/// Workspace initialization and view-configuration recovery helpers for `AppCoordinator`.
extension AppCoordinator {
    /// Idempotently creates Path C directories (`views/`, `inbox/`, `areas/`, `archive/`) and presets.
    public func initializeWorkspace() async {
        guard let session = activeSession else { return }
        isLoading = true
        errorBannerMessage = nil
        do {
            let result = try await session.initializeWorkspace()
            let normalizedSpecs = ensureAllTasksPreset(in: result.viewSpecs)
            viewPresets = normalizedSpecs
            viewLoadIssues = result.viewIssues
            hasLegacyInboxFile = result.initialization.hasLegacyInboxFile
            selectedViewSpec = resolvePreferredView(from: normalizedSpecs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    /// Optional non-destructive migration of legacy `inbox.md` tasks into Path C `inbox/<slug>--<id>.md`.
    @discardableResult
    public func migrateLegacyInboxToPathC() async -> Int {
        guard let session = activeSession else { return 0 }
        isLoading = true
        errorBannerMessage = nil
        defer { isLoading = false }
        do {
            let migrated = try await session.migrateLegacyInboxToPathC()
            await refreshAfterMutation()
            return migrated
        } catch {
            presentError(error)
            return 0
        }
    }

    /// Reloads `views/*.json` presets and reindexes markdown files without creating missing files.
    public func reloadWorkspaceConfiguration() async {
        guard let session = activeSession else { return }
        isLoading = true
        errorBannerMessage = nil
        do {
            let result = try await session.reloadViewsAndIndex()
            let normalizedSpecs = ensureAllTasksPreset(in: result.viewSpecs)
            viewPresets = normalizedSpecs
            viewLoadIssues = result.viewIssues
            selectedViewSpec = resolvePreferredView(from: normalizedSpecs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }
}
