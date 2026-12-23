import FocalCore
import Foundation

public enum ClipStorageBackendKind: String, Codable, Equatable, Sendable {
    case customICloudBookmark
    case iCloudUbiquityContainer
    case appGroupShared
    case localDocuments

    public var badgeTitle: String {
        switch self {
        case .customICloudBookmark: return "iCloud 绑定目录"
        case .iCloudUbiquityContainer: return "iCloud Drive"
        case .appGroupShared: return "共享容器"
        case .localDocuments: return "本机“文件”App"
        }
    }

    public var isICloudBacked: Bool {
        switch self {
        case .customICloudBookmark, .iCloudUbiquityContainer:
            return true
        case .appGroupShared, .localDocuments:
            return false
        }
    }
}

public struct ResolvedClipStorageLocation: Equatable, Sendable {
    public let rootURL: URL
    public let kind: ClipStorageBackendKind
    public let displayPath: String

    public init(rootURL: URL, kind: ClipStorageBackendKind, displayPath: String) {
        self.rootURL = rootURL
        self.kind = kind
        self.displayPath = displayPath
    }
}

/// Resolves and manages the target iCloud folder where clipped `.md` files are persisted.
/// Supports binding any iCloud Drive folder (e.g., Obsidian or Mac `desktop-clip-md` shared folder)
/// via Security-Scoped Bookmarks, falling back to Ubiquity iCloud Drive (`Documents/Clips`).
public struct ClipVaultLocationResolver: Sendable {
    public static let appGroupIdentifier = "group.com.focal.app"
    public static let ubiquityContainerIdentifier = "iCloud.com.focal.app"
    private static let bookmarkKey = "focal.clip.custom_folder_bookmark.v1"

    private let suiteName: String?

    public init(suiteName: String? = ClipVaultLocationResolver.appGroupIdentifier) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        if let suiteName, let shared = UserDefaults(suiteName: suiteName) {
            return shared
        }
        return .standard
    }

    /// Saves a security-scoped bookmark to an iCloud Drive (or Files.app) folder chosen by the user.
    @discardableResult
    public func bindCustomFolder(_ folderURL: URL) throws -> ResolvedClipStorageLocation {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        let data = try folderURL.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(data, forKey: Self.bookmarkKey)
        return ResolvedClipStorageLocation(
            rootURL: folderURL,
            kind: .customICloudBookmark,
            displayPath: Self.humanReadablePath(for: folderURL)
        )
    }

    public func clearCustomFolderBinding() {
        defaults.removeObject(forKey: Self.bookmarkKey)
    }

    public var hasCustomFolderBinding: Bool {
        defaults.data(forKey: Self.bookmarkKey) != nil
    }

    /// Resolves the active clip folder (`custom bookmark` -> `iCloud Ubiquity` -> `App Group` -> `Documents`).
    public func resolve(subfolderName: String = "Clips") -> ResolvedClipStorageLocation {
        let cleanSub = sanitizeSubfolder(subfolderName)

        if let bookmarkData = defaults.data(forKey: Self.bookmarkKey) {
            var isStale = false
            #if os(macOS)
            let resolveOpts: URL.BookmarkResolutionOptions = [.withSecurityScope]
            #else
            let resolveOpts: URL.BookmarkResolutionOptions = []
            #endif
            if let resolvedURL = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: resolveOpts,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                if isStale {
                    _ = try? bindCustomFolder(resolvedURL)
                }
                return ResolvedClipStorageLocation(
                    rootURL: resolvedURL,
                    kind: .customICloudBookmark,
                    displayPath: Self.humanReadablePath(for: resolvedURL)
                )
            }
        }

        let fm = FileManager.default
        if let ubiquity = fm.url(forUbiquityContainerIdentifier: Self.ubiquityContainerIdentifier)
            ?? fm.url(forUbiquityContainerIdentifier: nil) {
            let dir = ubiquity
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent(cleanSub, isDirectory: true)
            return ResolvedClipStorageLocation(
                rootURL: dir,
                kind: .iCloudUbiquityContainer,
                displayPath: "iCloud Drive/Focal/\(cleanSub)"
            )
        }

        #if os(macOS)
        let mobileDocsRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents", isDirectory: true)
        let focalContainerDocs = mobileDocsRoot
            .appendingPathComponent("iCloud~com~focal~app/Documents", isDirectory: true)
        if fm.fileExists(atPath: focalContainerDocs.path) {
            let dir = focalContainerDocs.appendingPathComponent(cleanSub, isDirectory: true)
            return ResolvedClipStorageLocation(
                rootURL: dir,
                kind: .iCloudUbiquityContainer,
                displayPath: "iCloud Drive/Focal/\(cleanSub)"
            )
        }
        let cloudDocs = mobileDocsRoot
            .appendingPathComponent("com~apple~CloudDocs", isDirectory: true)
        if fm.fileExists(atPath: cloudDocs.path) {
            let dir = cloudDocs.appendingPathComponent("Focal/\(cleanSub)", isDirectory: true)
            return ResolvedClipStorageLocation(
                rootURL: dir,
                kind: .iCloudUbiquityContainer,
                displayPath: "iCloud Drive/Focal/\(cleanSub)"
            )
        }
        #endif

        if let suiteName,
           let groupURL = fm.containerURL(forSecurityApplicationGroupIdentifier: suiteName) {
            let dir = groupURL.appendingPathComponent("Documents/\(cleanSub)", isDirectory: true)
            return ResolvedClipStorageLocation(
                rootURL: dir,
                kind: .appGroupShared,
                displayPath: "Focal 共享/\(cleanSub)"
            )
        }

        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = docs.appendingPathComponent(cleanSub, isDirectory: true)
        return ResolvedClipStorageLocation(
            rootURL: dir,
            kind: .localDocuments,
            displayPath: "我的 iPhone/Focal/\(cleanSub)"
        )
    }

    private func sanitizeSubfolder(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ \t\n"))
        return trimmed.isEmpty ? "Clips" : trimmed
    }

    private static func humanReadablePath(for url: URL) -> String {
        let path = url.path
        if let range = path.range(of: "com~apple~CloudDocs/") {
            return "iCloud Drive/" + path[range.upperBound...]
        }
        if path.contains("Mobile Documents") {
            return "iCloud Drive/" + url.lastPathComponent
        }
        return url.lastPathComponent.isEmpty ? path : url.lastPathComponent
    }
}
