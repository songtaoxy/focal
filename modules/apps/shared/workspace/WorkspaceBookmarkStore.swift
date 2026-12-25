import FocalCore
import Foundation

/// Persists and resolves the user's last opened Focal workspace directory via Security-Scoped Bookmarks.
public struct WorkspaceBookmarkStore: Sendable {
    public static let bookmarkKey = "focal.workspace.last_folder_bookmark.v1"
    public static let metadataKey = "focal.workspace.last_folder_meta.v1"

    public struct SavedMetadata: Codable, Equatable, Sendable {
        public let spaceID: String
        public let name: String
        public let lastPath: String

        public init(spaceID: String, name: String, lastPath: String) {
            self.spaceID = spaceID
            self.name = name
            self.lastPath = lastPath
        }
    }

    public struct ResolvedWorkspace: Equatable, Sendable {
        public let url: URL
        public let descriptor: SpaceDescriptor
        public let refreshedBookmark: Bool

        public init(url: URL, descriptor: SpaceDescriptor, refreshedBookmark: Bool) {
            self.url = url
            self.descriptor = descriptor
            self.refreshedBookmark = refreshedBookmark
        }
    }

    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        if let suiteName, let shared = UserDefaults(suiteName: suiteName) {
            return shared
        }
        return .standard
    }

    public var hasSavedWorkspace: Bool {
        defaults.data(forKey: Self.bookmarkKey) != nil
    }

    /// Saves a Security-Scoped Bookmark for `folderURL` and returns its canonical `SpaceDescriptor`.
    @discardableResult
    public func saveWorkspace(
        folderURL: URL,
        spaceID: String? = nil,
        name: String? = nil,
        alreadyAccessing: Bool = false
    ) throws -> SpaceDescriptor {
        let accessed = alreadyAccessing ? false : folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        let bookmarkData = try folderURL.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let descriptor = Self.makeSpaceDescriptor(for: folderURL, spaceID: spaceID, name: name)
        defaults.set(bookmarkData, forKey: Self.bookmarkKey)
        if let metaData = try? JSONEncoder().encode(
            SavedMetadata(spaceID: descriptor.id, name: descriptor.name, lastPath: descriptor.repoPath)
        ) {
            defaults.set(metaData, forKey: Self.metadataKey)
        }
        return descriptor
    }

    /// Resolves the saved Security-Scoped Bookmark, refreshing it automatically when stale.
    public func resolveSavedWorkspace() -> ResolvedWorkspace? {
        guard let bookmarkData = defaults.data(forKey: Self.bookmarkKey) else { return nil }
        var isStale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        guard let resolvedURL = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }

        let meta = defaults.data(forKey: Self.metadataKey).flatMap {
            try? JSONDecoder().decode(SavedMetadata.self, from: $0)
        }
        var refreshed = false
        if isStale, (try? saveWorkspace(folderURL: resolvedURL, spaceID: meta?.spaceID, name: meta?.name)) != nil {
            refreshed = true
        }
        let descriptor = Self.makeSpaceDescriptor(for: resolvedURL, spaceID: meta?.spaceID, name: meta?.name)
        return ResolvedWorkspace(url: resolvedURL, descriptor: descriptor, refreshedBookmark: refreshed)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.metadataKey)
    }

    /// Builds a canonical `SpaceDescriptor` with symlink-resolved path and stable sync bus path.
    public static func makeSpaceDescriptor(
        for folderURL: URL,
        spaceID: String? = nil,
        name: String? = nil,
        appSupportBaseURL: URL? = nil
    ) -> SpaceDescriptor {
        let resolvedURL = folderURL.resolvingSymlinksInPath().standardizedFileURL
        let folderName = (name?.isEmpty == false ? name! : resolvedURL.lastPathComponent)
        let rawID = (spaceID?.isEmpty == false ? spaceID! : folderName)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let safeID = AtomicFileWriter.sanitizeFileComponent(rawID.isEmpty ? "ios-space" : rawID)
        let base = appSupportBaseURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let busURL = base
            .appendingPathComponent("Focal/sync-buses", isDirectory: true)
            .appendingPathComponent(safeID, isDirectory: true)
        return SpaceDescriptor(
            id: safeID,
            name: folderName.isEmpty ? safeID : folderName,
            repoPath: resolvedURL.path,
            syncBusPath: busURL.path,
            isDefault: true
        )
    }
}

/// Retains a single active security-scoped URL and balances start/stop calls safely.
@MainActor
public final class WorkspaceSecurityScopeHolder {
    private var activeURL: URL?
    private var isAccessing = false

    public init() {}

    @discardableResult
    public func beginAccess(to url: URL) -> Bool {
        if let activeURL, activeURL.standardizedFileURL == url.standardizedFileURL, isAccessing {
            return true
        }
        endAccess()
        let started = url.startAccessingSecurityScopedResource()
        if started {
            activeURL = url
            isAccessing = true
        }
        return started
    }

    public func ensureAccess() {
        guard let activeURL else { return }
        if !isAccessing {
            isAccessing = activeURL.startAccessingSecurityScopedResource()
        }
    }

    public func endAccess() {
        if isAccessing, let activeURL {
            activeURL.stopAccessingSecurityScopedResource()
        }
        activeURL = nil
        isAccessing = false
    }
}
