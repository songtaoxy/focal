import Foundation
import FocalCore
import MTableKernel

/// Unified serial Actor coordinating bidirectional `.md` <-> `focal.mtable` sync with zero echo loops.
public actor VaultSyncCoordinator {
    public let vaultRootURL: URL
    public let store: PackageStore
    public let watermarks: VaultSyncWatermarkStore
    public let idIndex: FocalIDPrefixIndex

    private static let columnToYAMLKey: [ColumnID: String] = [
        FocalMTableColumns.uid: "id",
        FocalMTableColumns.title: "title",
        FocalMTableColumns.parentID: "parent_id",
        FocalMTableColumns.projectRef: "project_id",
        FocalMTableColumns.status: "status",
        FocalMTableColumns.priority: "priority",
        FocalMTableColumns.progress: "progress",
        FocalMTableColumns.weight: "weight",
        FocalMTableColumns.owner: "owner",
        FocalMTableColumns.members: "members",
        FocalMTableColumns.reporter: "reporter",
        FocalMTableColumns.reviewer: "reviewer",
        FocalMTableColumns.watchers: "watchers",
        FocalMTableColumns.start: "start",
        FocalMTableColumns.due: "due",
        FocalMTableColumns.sched: "sched",
        FocalMTableColumns.doneAt: "done",
        FocalMTableColumns.estMin: "est",
        FocalMTableColumns.actMin: "act",
        FocalMTableColumns.artifactPath: "artifact_path",
        FocalMTableColumns.phone: "phone",
        FocalMTableColumns.email: "email",
        FocalMTableColumns.geo: "geo",
        FocalMTableColumns.isPrivate: "private"
    ]

    public init(
        vaultRootURL: URL,
        store: PackageStore,
        watermarks: VaultSyncWatermarkStore,
        idIndex: FocalIDPrefixIndex? = nil
    ) {
        self.vaultRootURL = vaultRootURL.standardizedFileURL
        self.store = store
        self.watermarks = watermarks
        self.idIndex = idIndex ?? FocalIDPrefixIndex.build(vaultRootURL: vaultRootURL)
    }

    public static func open(
        vaultRootURL: URL,
        sidecarPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy(),
        storagePolicy: StoragePolicyConfig = .default
    ) async throws -> VaultSyncCoordinator {
        let stdVault = vaultRootURL.standardizedFileURL
        let bootstrap = try FocalMTableSchemaBootstrap.bootstrap(
            vaultRootURL: stdVault,
            sidecarPolicy: sidecarPolicy,
            storagePolicy: storagePolicy
        )
        let watermarks = try VaultSyncWatermarkStore(vaultRootURL: stdVault, sidecarPolicy: sidecarPolicy)
        let index = FocalIDPrefixIndex.build(vaultRootURL: stdVault)
        return VaultSyncCoordinator(vaultRootURL: stdVault, store: bootstrap.primaryStore, watermarks: watermarks, idIndex: index)
    }

    /// Scenario 1: ingests a single `.md` file into `focal.mtable` with YAML-SHA echo suppression.
    public func ingestMarkdown(at fileURL: URL) async throws -> MDToMTableIngestResult {
        try await MDToMTableIngestor.ingestFile(
            at: fileURL,
            vaultRootURL: vaultRootURL,
            store: store,
            watermarks: watermarks,
            idIndex: idIndex
        )
    }

    /// Scenario 1 batch scan: ingests all (or selected) `.md` files without deleting rows for moved/renamed files.
    public func ingestMarkdownChanges(at urls: [URL]? = nil) async throws -> MDToMTableBatchReport {
        let targets = urls ?? collectMarkdownFiles(in: vaultRootURL)
        var report = MDToMTableBatchReport()
        for url in targets {
            report.scannedCount += 1
            do {
                switch try await ingestMarkdown(at: url) {
                case .skippedPlainNote: report.skippedPlainCount += 1
                case .skippedUnchangedYAML: report.skippedUnchangedCount += 1
                case .skippedConflictTableWins: report.skippedConflictCount += 1
                case .inserted: report.insertedCount += 1
                case .updated: report.updatedCount += 1
                case .moved: report.movedCount += 1
                }
            } catch {
                let rel = MDToMTableIngestor.relativePath(of: url, vaultRootURL: vaultRootURL)
                report.errors.append("\(rel): \(error.localizedDescription)")
            }
        }
        return report
    }

    /// Scenario 2: commits structured edits to `focal.mtable` and optionally writes back YAML frontmatter.
    public func applyMTableEdit(
        rowID: RowID,
        updates: [ColumnID: String?],
        writeBackImmediately: Bool = true
    ) async throws -> MTableToMDWriteResult {
        let currentRows = LegacyPackageReader.snapshotRows(await store.snapshot)
        guard let existing = currentRows.first(where: { $0.id == rowID }) else {
            throw PackageStorageError(.invalidPackageLayout, "Row '\(rowID.rawValue)' not found in focal.mtable")
        }
        var mergedCells = existing.rawCells
        var ops: [WALOperation] = []
        var updatedYAMLKeys = Set<String>()
        for (colID, nextVal) in updates {
            mergedCells[colID] = nextVal
            if (existing.rawCells[colID] ?? nil) != nextVal {
                ops.append(.updateCell(rowID: rowID, columnID: colID, rawValue: nextVal))
            }
            if let key = Self.columnToYAMLKey[colID] {
                updatedYAMLKeys.insert(key)
            }
        }
        let rev: UInt64
        if ops.isEmpty {
            rev = await store.snapshot.token.revision
        } else {
            rev = try await store.appendBatchAndCommit(operations: ops).revision
        }

        guard writeBackImmediately else {
            let relPath = (mergedCells[FocalMTableColumns.sourceMD] ?? nil) ?? ""
            if !relPath.isEmpty {
                try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: rev, dirty: true, relPath: relPath)
                return .deferredMissingFile(rowID: rowID, expectedPath: relPath)
            }
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: rev, dirty: false, relPath: "")
            return .skippedNoSourceFile(rowID: rowID)
        }

        return try MTableToMDWriter.writeRow(
            rowID: rowID,
            rawCells: mergedCells,
            revision: rev,
            vaultRootURL: vaultRootURL,
            watermarks: watermarks,
            idIndex: idIndex,
            updatedKeys: updatedYAMLKeys.isEmpty ? nil : updatedYAMLKeys
        )
    }

    /// Inserts a lightweight todo stored strictly inside `focal.mtable` with empty `col_source_md` (0 `.md` files created).
    public func insertLightweightTodo(
        title: String,
        status: String = "todo",
        extraCells: [ColumnID: String?] = [:]
    ) async throws -> RowID {
        let uid = UniqueIDGenerator.shared.nextID(prefix: "TSK")
        let rowID = RowID(uid)
        var cells = extraCells
        cells[FocalMTableColumns.uid] = uid
        cells[FocalMTableColumns.kind] = cells[FocalMTableColumns.kind] ?? "task"
        cells[FocalMTableColumns.title] = title
        cells[FocalMTableColumns.status] = status
        cells[FocalMTableColumns.sourceMD] = nil
        let outcome = try await store.appendAndCommit(operation: .insertRow(rowID: rowID, rawCells: cells, atIndex: nil))
        try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: outcome.revision, dirty: false, relPath: "")
        return rowID
    }

    /// Retries all rows parked in `dirty_to_md = 1` (e.g. after iCloud placeholders finish downloading).
    public func flushPendingToMarkdown() async throws -> [MTableToMDWriteResult] {
        let dirty = try watermarks.dirtyRecords()
        guard !dirty.isEmpty else { return [] }
        let rows = LegacyPackageReader.snapshotRows(await store.snapshot)
        let rowByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id.rawValue, $0) })
        let rev = await store.snapshot.token.revision
        var results: [MTableToMDWriteResult] = []
        for record in dirty {
            guard let row = rowByID[record.rowID] else { continue }
            let result = try MTableToMDWriter.writeRow(
                rowID: row.id,
                rawCells: row.rawCells,
                revision: max(rev, record.lastMTableRev),
                vaultRootURL: vaultRootURL,
                watermarks: watermarks,
                idIndex: idIndex
            )
            results.append(result)
        }
        return results
    }

    /// Resolves a row's file path through `FocalPathResolver` and heals `col_source_md` if suffix/ID fallback matched.
    public func resolveAndHealPath(
        forRowID rowID: RowID,
        columnID: ColumnID = FocalMTableColumns.sourceMD
    ) async throws -> FocalPathResolutionResult {
        let rows = LegacyPackageReader.snapshotRows(await store.snapshot)
        guard let row = rows.first(where: { $0.id == rowID }),
              let raw = row.rawCells[columnID] ?? nil else { return .empty }
        let result = FocalPathResolver.resolve(
            raw,
            recordID: (row.rawCells[FocalMTableColumns.uid] ?? nil) ?? rowID.rawValue,
            vaultRootURL: vaultRootURL,
            idIndex: idIndex
        )
        if let corrected = result.pendingCorrectionPath, corrected != raw {
            _ = try await store.appendAndCommit(operation: .updateCell(rowID: rowID, columnID: columnID, rawValue: corrected))
        }
        return result
    }

    public func currentRevision() async -> UInt64 {
        await store.snapshot.token.revision
    }

    public func walByteSize() async -> UInt64 {
        let rel = await store.manifest.journalRelativePath
        let url = await store.packageURL.appendingPathComponent(rel)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private func collectMarkdownFiles(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name == FocalMTableIdentifiers.packageDirectoryName || name == ".git" || name == ".worktrees" {
                enumerator.skipDescendants(); continue
            }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            if url.pathExtension.lowercased() == "md" { urls.append(url.standardizedFileURL) }
        }
        return urls.sorted { $0.path < $1.path }
    }
}
