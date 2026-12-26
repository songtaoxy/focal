import FocalCore
import Foundation

/// Multi-mount unified Vault scanning, clip querying, promotion, and nearest-mount archiving for `SpaceSession`.
public extension SpaceSession {
    /// Opens a unified `VaultDescriptor` off `@MainActor` with isolated `vault_<id>.sqlite` storage.
    static func openVaultInBackground(
        vault: VaultDescriptor,
        globalFilterConfig: VaultFilterConfig = .defaultGlobal,
        deviceID: String = "local-device",
        databaseURL: URL? = nil,
        onExternalChange: ChangeHandler? = nil
    ) async throws -> (session: SpaceSession, openResult: SpaceOpenResult) {
        let resolvedDB = databaseURL ?? VaultRegistryStore.databaseURL(for: vault.id)
        let space = vault.toSpaceDescriptor()
        let session = try await Task.detached(priority: .userInitiated) {
            try SpaceSession(
                space: space,
                deviceID: deviceID,
                databaseURL: resolvedDB,
                vault: vault,
                globalFilterConfig: globalFilterConfig
            )
        }.value
        let result = try await session.open(onExternalChange: onExternalChange)
        return (session, result)
    }

    func currentVault() -> VaultDescriptor? { activeVault }
    func currentVaultFilterConfig() -> VaultFilterConfig { activeFilterConfig }
    func lastScanResult() -> VaultScanResult? { lastVaultScanResult }

    /// Applies updated Vault mounts/filter rules and resyncs immediately (invalidating negative cache on signature drift).
    @discardableResult
    func updateVaultConfiguration(
        _ vault: VaultDescriptor,
        globalFilterConfig: VaultFilterConfig = .defaultGlobal
    ) async throws -> VaultScanResult {
        let prevSig = activeVault.map { $0.filterConfig.resolved(against: activeFilterConfig).signature }
        let nextSig = vault.filterConfig.resolved(against: globalFilterConfig).signature
        activeVault = vault
        activeFilterConfig = globalFilterConfig
        return try await syncVaultRepository(forceRebuildNegativeCache: prevSig != nextSig)
    }

    /// Scans all mounted directories with `CompiledVaultFilter`, negative mtime cache, and atomic `SpaceTaskIndex` sync.
    @discardableResult
    func syncVaultRepository(forceRebuildNegativeCache: Bool = false) async throws -> VaultScanResult {
        guard let vault = activeVault else {
            let fallback = VaultDescriptor.from(space: space, filterConfig: activeFilterConfig)
            let scan = VaultDirectoryScanner(filter: CompiledVaultFilter(config: activeFilterConfig)).scan(vault: fallback)
            return scan
        }
        let negativeCache: NegativeMtimeCache
        if forceRebuildNegativeCache {
            negativeCache = NegativeMtimeCache()
        } else {
            negativeCache = (try? await store.loadNegativeCache()) ?? NegativeMtimeCache()
        }
        let resolvedConfig = vault.filterConfig.resolved(against: activeFilterConfig)
        let filter = CompiledVaultFilter(config: resolvedConfig)
        let scan = await Task.detached(priority: .userInitiated) {
            VaultDirectoryScanner(filter: filter).scan(vault: vault, negativeCache: negativeCache)
        }.value
        let hashes = Self.computeRecordHashes(for: scan, in: vault)
        _ = try await store.syncVaultScan(vault: vault, scan: scan, hashesByPath: hashes)
        lastVaultScanResult = scan
        return scan
    }

    /// Indexed fast query returning `record_kind = 'clip'` documents without polluting normal task views.
    func fetchClipRecords(
        mountID: String? = nil,
        projectID: String? = nil,
        includePrivate: Bool = true,
        searchQuery: String? = nil,
        limit: Int = 200
    ) async throws -> [TaskFileDocument] {
        try await store.fetchClipRecords(
            mountID: mountID,
            projectID: projectID,
            includePrivate: includePrivate,
            searchQuery: searchQuery,
            limit: limit
        )
    }

    /// Losslessly promotes a `clip: Y` Markdown record to `task: Y` on disk and updates `SpaceTaskIndex` immediately.
    @discardableResult
    func promoteVaultClipToTask(
        _ clip: TaskFileDocument,
        defaultParentID: String? = nil,
        scope: String = "default"
    ) async throws -> TaskFileDocument {
        guard let fileURL = resolveAbsoluteURL(for: clip) else {
            throw SpaceSessionError.invalidRelativePath(clip.filePath)
        }
        let before = try Data(contentsOf: fileURL)
        let promoted = try TaskFrontmatterCodec.promoteClipToTask(
            data: before,
            filePath: clip.filePath,
            defaultParentID: defaultParentID
        )
        if promoted.didPromote {
            try AtomicFileWriter.write(promoted.data, to: fileURL)
            if clip.mountID == nil || clip.mountID == activeVault?.primaryMount?.id {
                await pathCUndo.record(PathCFileUndoEntry(
                    label: "剪藏转待办：\(clip.title)",
                    scope: scope,
                    mutations: [PathCFileMutation(relativePath: clip.filePath, beforeBytes: before, afterBytes: promoted.data)]
                ))
                recordUndoSource(.pathC)
            }
        }
        let mtime = Self.fileModificationTime(at: fileURL)
        let hash = Self.contentHashHex(for: promoted.data)
        let doc = TaskFileDocument(
            anchorID: promoted.document.anchorID,
            filePath: promoted.document.filePath,
            projectPath: promoted.document.projectPath,
            parentAnchorID: promoted.document.parentAnchorID,
            section: promoted.document.section,
            orderKey: promoted.document.orderKey,
            status: promoted.document.status,
            title: promoted.document.title,
            meta: promoted.document.meta,
            bodyMarkdown: promoted.document.bodyMarkdown,
            archivedFrom: promoted.document.archivedFrom,
            created: promoted.document.created,
            updated: promoted.document.updated,
            lineEnding: promoted.document.lineEnding,
            rawFrontmatter: promoted.document.rawFrontmatter,
            extraFrontmatter: promoted.document.extraFrontmatter,
            projectID: promoted.document.projectID ?? clip.projectID,
            parentProjectID: promoted.document.parentProjectID ?? clip.parentProjectID,
            mountID: clip.mountID,
            recordKind: .task
        )
        try await store.promoteClipToTask(doc, fileMtime: mtime, contentHash: hash)
        return doc
    }

    /// Archives a clip into its owning mount's `<mount>/archive/YYYY-MM/` directory.
    @discardableResult
    func archiveVaultClip(_ clip: TaskFileDocument, date: Date = Date()) async throws -> String {
        guard let vault = activeVault, let sourceURL = resolveAbsoluteURL(for: clip) else {
            throw SpaceSessionError.invalidRelativePath(clip.filePath)
        }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM"
        let monthKey = fmt.string(from: date)
        guard let resolved = VaultDirectoryScanner.resolveArchivePath(
            forFileAbsolutePath: sourceURL.path,
            in: vault,
            monthKey: monthKey
        ) else {
            throw SpaceSessionError.invalidRelativePath(clip.filePath)
        }
        let targetURL = Self.uniqueDestinationURL(for: resolved.archiveAbsoluteURL)
        let fm = FileManager.default
        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: sourceURL, to: targetURL)
        _ = try await syncVaultRepository()
        return resolved.archiveRelativePath
    }

    func resolveAbsoluteURL(for record: TaskFileDocument) -> URL? {
        if let vault = activeVault {
            if let mountID = record.mountID,
               let mount = vault.mounts.first(where: { $0.id == mountID }),
               !mount.path.isEmpty {
                return URL(fileURLWithPath: mount.path, isDirectory: true)
                    .appendingPathComponent(record.filePath)
            }
            if let primary = vault.primaryMount, !primary.path.isEmpty {
                return URL(fileURLWithPath: primary.path, isDirectory: true)
                    .appendingPathComponent(record.filePath)
            }
        }
        return repoRootURL.appendingPathComponent(record.filePath)
    }

    private static func computeRecordHashes(for scan: VaultScanResult, in vault: VaultDescriptor) -> [String: String] {
        var mountRoots: [String: URL] = [:]
        for mount in vault.mounts where !mount.path.isEmpty {
            mountRoots[mount.id] = URL(fileURLWithPath: mount.path, isDirectory: true)
        }
        var hashes: [String: String] = [:]
        hashes.reserveCapacity(scan.records.count)
        for doc in scan.records {
            let mountID = doc.mountID ?? ""
            let compositeKey = "\(mountID)::\(doc.filePath)"
            guard let root = mountRoots[mountID] else { continue }
            let url = root.appendingPathComponent(doc.filePath)
            if let data = try? Data(contentsOf: url) {
                hashes[compositeKey] = contentHashHex(for: data)
            }
        }
        return hashes
    }

    private static func uniqueDestinationURL(for candidate: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let dir = candidate.deletingLastPathComponent()
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            let next = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: next.path) { return next }
            index += 1
        }
    }
}
