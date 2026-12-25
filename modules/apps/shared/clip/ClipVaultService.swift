import FocalCore
import Foundation

/// Off-main-thread actor coordinating settings, 500-item deduplication history, and iCloud `.md` writes.
public actor ClipVaultService {
    public static let shared = ClipVaultService()

    private static let settingsKey = "focal.clip.settings.v1"
    private static let dedupKey = "focal.clip.dedup_entries.v1"

    private let locationResolver: ClipVaultLocationResolver
    private let suiteName: String?
    let overrideRootURL: URL?

    public init(
        locationResolver: ClipVaultLocationResolver = ClipVaultLocationResolver(),
        suiteName: String? = ClipVaultLocationResolver.appGroupIdentifier,
        overrideRootURL: URL? = nil
    ) {
        self.locationResolver = locationResolver
        self.suiteName = suiteName
        self.overrideRootURL = overrideRootURL
    }

    private var defaults: UserDefaults {
        if let suiteName, let shared = UserDefaults(suiteName: suiteName) {
            return shared
        }
        return .standard
    }

    public func loadSettings() -> ClipSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              let decoded = try? JSONDecoder().decode(ClipSettings.self, from: data) else {
            return ClipSettings()
        }
        return decoded
    }

    public func saveSettings(_ settings: ClipSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.settingsKey)
        }
    }

    public func currentLocation() -> ResolvedClipStorageLocation {
        if let overrideRootURL {
            return ResolvedClipStorageLocation(
                rootURL: overrideRootURL,
                kind: .customICloudBookmark,
                displayPath: overrideRootURL.path
            )
        }
        if let active = resolveActiveVaultLocation() {
            return active.location
        }
        return locationResolver.resolve(subfolderName: loadSettings().subfolderName)
    }

    func currentSecurityScopeURL() -> URL {
        resolveActiveVaultLocation()?.scopeURL ?? currentLocation().rootURL
    }

    @discardableResult
    public func bindCustomICloudFolder(_ url: URL) throws -> ResolvedClipStorageLocation {
        try locationResolver.bindCustomFolder(url)
    }

    public func resetToDefaultICloudFolder() -> ResolvedClipStorageLocation {
        locationResolver.clearCustomFolderBinding()
        return currentLocation()
    }

    /// Previews the exact target path in iCloud (`.../YYYYMMDD-HHmmss-slug.md`).
    public func previewTargetRelativePath(for request: ClipDraftRequest) -> String {
        let subDirs = ClipMarkdownBuilder.resolveSubDir(
            dirMode: request.dirMode,
            site: request.site,
            createdAt: request.createdAt
        )
        let baseName = ClipMarkdownBuilder.buildBaseFilename(
            title: request.title,
            excerpt: request.activeExcerpt,
            createdAt: request.createdAt,
            slugOverride: request.slugOverride
        )
        let loc = currentLocation()
        let scopeURL = currentSecurityScopeURL()
        let accessed = scopeURL.startAccessingSecurityScopedResource()
        defer { if accessed { scopeURL.stopAccessingSecurityScopedResource() } }

        let fullPreview = ClipAtomicVaultWriter.previewTargetPath(
            rootURL: loc.rootURL,
            subDirSegments: subDirs,
            filename: baseName
        )
        let finalName = (fullPreview as NSString).lastPathComponent
        return subDirs.isEmpty ? finalName : "\(subDirs.joined(separator: "/"))/\(finalName)"
    }

    /// Renders, deduplicates, and atomically writes a `.md` clip into the resolved iCloud folder.
    public func saveClip(
        _ request: ClipDraftRequest,
        allowDuplicateOverride: Bool = false
    ) throws -> ClipSaveOutcome {
        let excerpt = request.activeExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty else {
            throw ClipVaultServiceError.emptyExcerpt
        }

        let resolvedTitle = ClipMarkdownBuilder.deriveTitle(
            title: request.title,
            excerpt: excerpt,
            sourceTitle: request.sourceTitle
        )
        let selectionType = ClipSelectionType.classify(excerpt)
        #if os(iOS)
        let defaultSourceType = "ios"
        #else
        let defaultSourceType = "desktop"
        #endif
        let payload = ClipMarkdownPayload(
            title: resolvedTitle,
            createdAt: request.createdAt,
            sourceUrl: request.sourceUrl,
            sourceTitle: request.sourceTitle,
            site: request.site.isEmpty ? defaultSourceType : request.site,
            selectionType: selectionType,
            content: excerpt,
            context: request.contextText,
            includeContext: request.includeContext,
            thought: request.thought,
            tags: request.tags,
            quoteExcerpt: request.quoteExcerpt,
            sourceType: defaultSourceType,
            sourceApp: request.sourceApp,
            sourceBundleId: request.sourceBundleId
        )
        let document = ClipMarkdownBuilder.buildDocument(payload)
        let subDirs = ClipMarkdownBuilder.resolveSubDir(
            dirMode: request.dirMode,
            site: payload.site,
            createdAt: request.createdAt
        )
        let baseFilename = ClipMarkdownBuilder.buildBaseFilename(
            title: resolvedTitle,
            excerpt: excerpt,
            createdAt: request.createdAt,
            slugOverride: request.slugOverride
        )
        let fpInput = ClipFingerprintInput(
            sourceUrl: request.sourceUrl,
            excerpt: excerpt,
            includeContext: request.includeContext,
            context: request.contextText,
            thought: request.thought,
            title: resolvedTitle,
            slug: request.slugOverride,
            tags: request.tags,
            dirMode: request.dirMode.rawValue,
            quoteExcerpt: request.quoteExcerpt
        )
        let fingerprint = ClipDeduplicator.computeFingerprint(fpInput)
        let bodyHash = ClipDeduplicator.computeNormalizedBodyHash(fromDocument: document)

        let loc = currentLocation()
        let scopeURL = currentSecurityScopeURL()
        let accessed = scopeURL.startAccessingSecurityScopedResource()
        defer { if accessed { scopeURL.stopAccessingSecurityScopedResource() } }

        let entries = loadDedupEntries()
        if !allowDuplicateOverride {
            let dirIndex = ClipAtomicVaultWriter.buildDirectoryBodyHashIndex(
                rootURL: loc.rootURL,
                subDirSegments: subDirs
            )
            if let dup = ClipDeduplicator.findMatch(
                fingerprint: fingerprint,
                contentHash: bodyHash,
                entries: entries,
                directoryHashIndex: dirIndex
            ) {
                throw ClipVaultServiceError.duplicateDetected(dup)
            }
        }

        let written = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: loc.rootURL,
            subDirSegments: subDirs,
            filename: baseFilename,
            content: document,
            coordinateForICloud: loc.kind.isICloudBacked
        )
        let iso = ClipMarkdownBuilder.formatTimestampParts(request.createdAt).isoLocal
        let newEntry = ClipDedupEntry(
            fingerprint: fingerprint,
            savedAtIso: iso,
            relativePath: written.relativePath,
            fullPath: written.fullPath,
            title: resolvedTitle,
            contentHash: bodyHash
        )
        saveDedupEntries(ClipDeduplicator.upsertEntry(newEntry, into: entries))

        return ClipSaveOutcome(
            finalFilename: written.finalFilename,
            relativePath: written.relativePath,
            fullPath: written.fullPath,
            title: resolvedTitle,
            fingerprint: fingerprint,
            contentHash: bodyHash,
            savedAtIso: iso,
            isICloudBacked: loc.kind.isICloudBacked
        )
    }

    private func loadDedupEntries() -> [ClipDedupEntry] {
        guard let data = defaults.data(forKey: Self.dedupKey),
              let decoded = try? JSONDecoder().decode([ClipDedupEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveDedupEntries(_ entries: [ClipDedupEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.dedupKey)
        }
    }
}
