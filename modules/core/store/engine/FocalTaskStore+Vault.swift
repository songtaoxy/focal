import Foundation

extension StoreWriteActor {
    func syncVaultScan(vault: VaultDescriptor, scan: VaultScanResult, hashesByPath: [String: String]) throws -> Int {
        let changed = try pathCIndexer.syncVaultScan(vault: vault, scan: scan, hashesByPath: hashesByPath)
        if changed > 0 { bumpWriteGeneration() }
        return changed
    }

    func saveNegativeCache(_ cache: NegativeMtimeCache, vault: VaultDescriptor) throws {
        try pathCIndexer.saveNegativeCache(cache, vault: vault)
        bumpWriteGeneration()
    }

    func promoteClipToTask(document: TaskFileDocument, fileMtime: Double, contentHash: String) throws {
        try pathCIndexer.promoteClipToTask(document: document, fileMtime: fileMtime, contentHash: contentHash)
        bumpWriteGeneration()
    }

    func fetchNegativeCache(mountID: String?) throws -> NegativeMtimeCache {
        try PathCStoreIndexer.fetchNegativeCache(stmtCache: stmtCache, mountID: mountID)
    }

    func fetchClipRecords(
        mountID: String?,
        projectID: String?,
        includePrivate: Bool,
        searchQuery: String?,
        limit: Int
    ) throws -> [TaskFileDocument] {
        try PathCStoreIndexer.fetchClipRecords(
            stmtCache: stmtCache,
            mountID: mountID,
            projectID: projectID,
            includePrivate: includePrivate,
            searchQuery: searchQuery,
            limit: limit
        )
    }
}

extension StoreReadActor {
    func fetchNegativeCache(mountID: String?) throws -> NegativeMtimeCache {
        try PathCStoreIndexer.fetchNegativeCache(stmtCache: stmtCache, mountID: mountID)
    }

    func fetchClipRecords(
        mountID: String?,
        projectID: String?,
        includePrivate: Bool,
        searchQuery: String?,
        limit: Int
    ) throws -> [TaskFileDocument] {
        try PathCStoreIndexer.fetchClipRecords(
            stmtCache: stmtCache,
            mountID: mountID,
            projectID: projectID,
            includePrivate: includePrivate,
            searchQuery: searchQuery,
            limit: limit
        )
    }
}

extension FocalTaskStore {
    /// Synchronizes a V3 multi-mount `VaultScanResult`, persisting mounts and negative mtime cache atomically.
    @discardableResult
    public func syncVaultScan(
        vault: VaultDescriptor,
        scan: VaultScanResult,
        hashesByPath: [String: String] = [:]
    ) async throws -> Int {
        try await writer.syncVaultScan(vault: vault, scan: scan, hashesByPath: hashesByPath)
    }

    /// Persists the `NegativeMtimeCache` into SQLite `ignored_files_cache` for zero-read wake-up scans.
    public func saveNegativeCache(_ cache: NegativeMtimeCache, vault: VaultDescriptor) async throws {
        try await writer.saveNegativeCache(cache, vault: vault)
    }

    /// Restores the persisted `NegativeMtimeCache` from SQLite `ignored_files_cache`.
    public func loadNegativeCache(mountID: String? = nil) async throws -> NegativeMtimeCache {
        if let reader {
            return try await reader.fetchNegativeCache(mountID: mountID)
        }
        return try await writer.fetchNegativeCache(mountID: mountID)
    }

    /// Fast indexed query for `record_kind = 'clip'` documents without polluting normal task views.
    public func fetchClipRecords(
        mountID: String? = nil,
        projectID: String? = nil,
        includePrivate: Bool = true,
        searchQuery: String? = nil,
        limit: Int = 200
    ) async throws -> [TaskFileDocument] {
        if let reader {
            return try await reader.fetchClipRecords(
                mountID: mountID,
                projectID: projectID,
                includePrivate: includePrivate,
                searchQuery: searchQuery,
                limit: limit
            )
        }
        return try await writer.fetchClipRecords(
            mountID: mountID,
            projectID: projectID,
            includePrivate: includePrivate,
            searchQuery: searchQuery,
            limit: limit
        )
    }

    /// Updates SQLite immediately after promoting a `clip: Y` Markdown record to `task: Y`.
    public func promoteClipToTask(
        _ document: TaskFileDocument,
        fileMtime: Double = 0,
        contentHash: String = ""
    ) async throws {
        try await writer.promoteClipToTask(document: document, fileMtime: fileMtime, contentHash: contentHash)
    }
}
