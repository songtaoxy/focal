import FocalCore
import Foundation

/// Browsing, archiving, restoring, and trashing helpers for `ClipVaultService`
/// executed off the main thread with security-scoped bookmark handling.
public extension ClipVaultService {
    /// Returns whether a custom security-scoped folder bookmark is currently bound.
    func hasCustomFolderBinding() -> Bool {
        overrideRootURL == nil && currentLocation().kind == .customICloudBookmark
    }

    /// Scans the active Clip Vault folder recursively and returns sorted items plus counts.
    func listClips() -> ClipVaultSnapshot {
        withScopedLocation { loc in
            ClipVaultBrowser.scan(
                rootURL: loc.rootURL,
                coordinateForICloud: loc.kind.isICloudBacked
            )
        }
    }

    /// Reads the raw UTF-8 Markdown content of a clip identified by its relative path.
    func readRawClipMarkdown(relativePath: String) throws -> String {
        try withScopedLocation { loc in
            try ClipVaultBrowser.readRawMarkdown(
                rootURL: loc.rootURL,
                relativePath: relativePath,
                coordinateForICloud: loc.kind.isICloudBacked
            )
        }
    }

    /// Moves a pending clip into `archive/YYYY-MM/` with collision-free naming.
    @discardableResult
    func archiveClip(relativePath: String, date: Date = Date()) throws -> String {
        try withScopedLocation { loc in
            try ClipVaultBrowser.archiveClip(
                rootURL: loc.rootURL,
                relativePath: relativePath,
                date: date,
                coordinateForICloud: loc.kind.isICloudBacked
            )
        }
    }

    /// Restores an archived clip back to the vault root directory.
    @discardableResult
    func restoreClip(relativePath: String) throws -> String {
        try withScopedLocation { loc in
            try ClipVaultBrowser.restoreClip(
                rootURL: loc.rootURL,
                relativePath: relativePath,
                coordinateForICloud: loc.kind.isICloudBacked
            )
        }
    }

    /// Moves a clip inside the vault to the system Trash.
    func trashClip(relativePath: String) throws {
        try withScopedLocation { loc in
            try ClipVaultBrowser.trashClip(
                rootURL: loc.rootURL,
                relativePath: relativePath,
                coordinateForICloud: loc.kind.isICloudBacked
            )
        }
    }

    private func withScopedLocation<T>(_ body: (ResolvedClipStorageLocation) throws -> T) rethrows -> T {
        let loc = currentLocation()
        let scopeURL = currentSecurityScopeURL()
        let accessed = scopeURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { scopeURL.stopAccessingSecurityScopedResource() }
        }
        return try body(loc)
    }
}
