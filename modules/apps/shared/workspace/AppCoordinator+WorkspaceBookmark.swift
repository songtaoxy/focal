import FocalCore
import Foundation

/// Persists, restores, and refreshes security-scoped workspace folder access on iOS/macOS.
@MainActor
public extension AppCoordinator {
    private static var workspaceScopeHolder = WorkspaceSecurityScopeHolder()

    /// Saves a Security-Scoped Bookmark for `folderURL`, retains active access, and opens the space.
    func openAndRememberFolder(_ folderURL: URL, store: WorkspaceBookmarkStore = WorkspaceBookmarkStore()) async {
        let accessed = Self.workspaceScopeHolder.beginAccess(to: folderURL)
        let descriptor: SpaceDescriptor
        do {
            descriptor = try store.saveWorkspace(folderURL: folderURL, alreadyAccessing: accessed)
        } catch {
            // Fall back to opening the folder for the current session while surfacing the bookmark error.
            descriptor = WorkspaceBookmarkStore.makeSpaceDescriptor(for: folderURL)
            presentError(error)
        }
        await openSpace(descriptor)
    }

    /// Restores the last bookmarked workspace on cold start if no space is active yet.
    @discardableResult
    func restoreLastWorkspaceIfNeeded(store: WorkspaceBookmarkStore = WorkspaceBookmarkStore()) async -> Bool {
        guard activeSpace == nil, let resolved = store.resolveSavedWorkspace() else {
            return false
        }
        _ = Self.workspaceScopeHolder.beginAccess(to: resolved.url)
        await openSpace(resolved.descriptor)
        return activeSpace != nil
    }

    /// Re-acquires security-scoped access and reindexes files when the app returns to foreground.
    func refreshWorkspaceOnForeground(store: WorkspaceBookmarkStore = WorkspaceBookmarkStore()) async {
        if activeSpace == nil {
            _ = await restoreLastWorkspaceIfNeeded(store: store)
            return
        }
        if let resolved = store.resolveSavedWorkspace() {
            _ = Self.workspaceScopeHolder.beginAccess(to: resolved.url)
        } else {
            Self.workspaceScopeHolder.ensureAccess()
        }
        await reindexAll()
    }

    /// Releases the retained security-scoped URL (e.g. when clearing workspace binding).
    func releaseWorkspaceSecurityScope() {
        Self.workspaceScopeHolder.endAccess()
    }
}
