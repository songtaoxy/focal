import FocalCore
import Foundation

/// Persisted App Group routing payload pointing desktop and iOS Share Extension clips
/// to the currently active Vault's `<clipTargetMount>/<clipSubdirectory>`.
public struct ActiveVaultClipTarget: Codable, Equatable, Sendable {
    public let vaultID: String
    public let mountID: String
    public let mountPath: String
    public let clipSubdirectory: String
    public let isICloudBacked: Bool
    public let bookmarkData: Data?

    public init(
        vaultID: String,
        mountID: String,
        mountPath: String,
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        isICloudBacked: Bool = false,
        bookmarkData: Data? = nil
    ) {
        self.vaultID = vaultID
        self.mountID = mountID
        self.mountPath = mountPath
        self.clipSubdirectory = VaultDescriptor.normalizeSubdirectory(clipSubdirectory)
        self.isICloudBacked = isICloudBacked
        self.bookmarkData = bookmarkData
    }
}

public extension ClipVaultService {
    static let activeVaultTargetKey = "focal.clip.active_vault_target.v1"

    /// Routes subsequent desktop and iOS clip writes into `<mountURL>/<clipSubdirectory>`.
    @discardableResult
    func setActiveVaultClipTarget(
        vaultID: String,
        mountID: String,
        mountURL: URL,
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        isICloudBacked: Bool = false,
        saveBookmark: Bool = true,
        alreadyAccessing: Bool = false
    ) throws -> ResolvedClipStorageLocation {
        let resolvedMount = mountURL.resolvingSymlinksInPath().standardizedFileURL
        var bookmarkData: Data?
        if saveBookmark {
            let accessed = alreadyAccessing ? false : resolvedMount.startAccessingSecurityScopedResource()
            defer { if accessed { resolvedMount.stopAccessingSecurityScopedResource() } }
            #if os(macOS)
            let options: URL.BookmarkCreationOptions = [.withSecurityScope]
            #else
            let options: URL.BookmarkCreationOptions = []
            #endif
            bookmarkData = try? resolvedMount.bookmarkData(
                options: options,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        let target = ActiveVaultClipTarget(
            vaultID: vaultID,
            mountID: mountID,
            mountPath: resolvedMount.path,
            clipSubdirectory: clipSubdirectory,
            isICloudBacked: isICloudBacked,
            bookmarkData: bookmarkData
        )
        let data = try JSONEncoder().encode(target)
        activeTargetDefaults.set(data, forKey: Self.activeVaultTargetKey)
        let clipURL = resolvedMount.appendingPathComponent(target.clipSubdirectory, isDirectory: true)
        return ResolvedClipStorageLocation(
            rootURL: clipURL,
            kind: isICloudBacked ? .customICloudBookmark : .localDocuments,
            displayPath: ClipVaultLocationResolver.humanReadablePath(for: clipURL)
        )
    }

    func clearActiveVaultClipTarget() {
        activeTargetDefaults.removeObject(forKey: Self.activeVaultTargetKey)
    }

    func activeVaultClipTarget() -> ActiveVaultClipTarget? {
        guard let data = activeTargetDefaults.data(forKey: Self.activeVaultTargetKey) else { return nil }
        return try? JSONDecoder().decode(ActiveVaultClipTarget.self, from: data)
    }

    /// Resolves the active Vault clip directory alongside its owning mount root URL for security scoping.
    func resolveActiveVaultLocation() -> (location: ResolvedClipStorageLocation, scopeURL: URL)? {
        guard overrideRootURL == nil, let target = activeVaultClipTarget() else { return nil }
        let mountURL: URL
        if let bookmark = target.bookmarkData {
            var isStale = false
            #if os(macOS)
            let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let options: URL.BookmarkResolutionOptions = []
            #endif
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: options,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                mountURL = resolved
            } else {
                mountURL = URL(fileURLWithPath: target.mountPath, isDirectory: true)
            }
        } else {
            mountURL = URL(fileURLWithPath: target.mountPath, isDirectory: true)
        }
        let clipURL = mountURL.appendingPathComponent(target.clipSubdirectory, isDirectory: true)
        let loc = ResolvedClipStorageLocation(
            rootURL: clipURL,
            kind: target.isICloudBacked ? .customICloudBookmark : .localDocuments,
            displayPath: ClipVaultLocationResolver.humanReadablePath(for: clipURL)
        )
        return (loc, mountURL)
    }

    private var activeTargetDefaults: UserDefaults {
        if let shared = UserDefaults(suiteName: ClipVaultLocationResolver.appGroupIdentifier) {
            return shared
        }
        return .standard
    }
}
