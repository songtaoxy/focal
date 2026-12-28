import Foundation
import FocalCore
import MTableKernel

/// Outcome of committing one multi-row batch edit to `focal.mtable` and syncing linked `.md` headers.
public struct BatchRowEditReport: Sendable, Equatable {
    public let revision: UInt64
    public let updatedRowCount: Int
    public let skippedRowIDs: [RowID]
    public let writeResults: [MTableToMDWriteResult]
    public let errors: [String]

    public init(
        revision: UInt64,
        updatedRowCount: Int,
        skippedRowIDs: [RowID] = [],
        writeResults: [MTableToMDWriteResult] = [],
        errors: [String] = []
    ) {
        self.revision = revision
        self.updatedRowCount = updatedRowCount
        self.skippedRowIDs = skippedRowIDs
        self.writeResults = writeResults
        self.errors = errors
    }
}

/// Outcome of deleting rows from `focal.mtable` with orphan-child promotion and optional `.md` trashing.
public struct DeleteRowsReport: Sendable, Equatable {
    public let revision: UInt64
    public let deletedRowIDs: [RowID]
    public let promotedChildRowIDs: [RowID]
    public let trashedMarkdownPaths: [String]
    public let retainedMarkdownPaths: [String]
    public let missingOrRejectedPaths: [String]
    public let errors: [String]

    public init(
        revision: UInt64,
        deletedRowIDs: [RowID],
        promotedChildRowIDs: [RowID] = [],
        trashedMarkdownPaths: [String] = [],
        retainedMarkdownPaths: [String] = [],
        missingOrRejectedPaths: [String] = [],
        errors: [String] = []
    ) {
        self.revision = revision
        self.deletedRowIDs = deletedRowIDs
        self.promotedChildRowIDs = promotedChildRowIDs
        self.trashedMarkdownPaths = trashedMarkdownPaths
        self.retainedMarkdownPaths = retainedMarkdownPaths
        self.missingOrRejectedPaths = missingOrRejectedPaths
        self.errors = errors
    }
}

extension VaultSyncCoordinator {
    /// Applies structured field updates across multiple rows in a single atomic WAL commit and batch writes back `.md` frontmatter.
    public func batchApplyMTableEdit(
        rowIDs: [RowID],
        updates: [ColumnID: String?],
        writeBackImmediately: Bool = true
    ) async throws -> BatchRowEditReport {
        let uniqueIDs = Self.deduplicated(rowIDs)
        guard !uniqueIDs.isEmpty else {
            let rev = await store.snapshot.token.revision
            return BatchRowEditReport(revision: rev, updatedRowCount: 0)
        }
        let currentRows = LegacyPackageReader.snapshotRows(await store.snapshot)
        let rowsByID = Dictionary(uniqueKeysWithValues: currentRows.map { ($0.id, $0) })

        var ops: [WALOperation] = []
        var updatedYAMLKeys = Set<String>()
        for colID in updates.keys {
            if let key = Self.columnToYAMLKey[colID] {
                updatedYAMLKeys.insert(key)
            }
        }

        var mergedTargets: [(id: RowID, cells: [ColumnID: String?])] = []
        var skippedRowIDs: [RowID] = []
        for rowID in uniqueIDs {
            guard let existing = rowsByID[rowID] else {
                skippedRowIDs.append(rowID)
                continue
            }
            var mergedCells = existing.rawCells
            for (colID, nextVal) in updates {
                mergedCells[colID] = nextVal
                if (existing.rawCells[colID] ?? nil) != nextVal {
                    ops.append(.updateCell(rowID: rowID, columnID: colID, rawValue: nextVal))
                }
            }
            mergedTargets.append((id: rowID, cells: mergedCells))
        }

        let rev: UInt64
        if ops.isEmpty {
            rev = await store.snapshot.token.revision
        } else {
            rev = try await store.appendBatchAndCommit(operations: ops).revision
        }

        var writeResults: [MTableToMDWriteResult] = []
        var errors: [String] = []
        for target in mergedTargets {
            if !writeBackImmediately {
                let relPath = (target.cells[FocalMTableColumns.sourceMD] ?? nil) ?? ""
                do {
                    if !relPath.isEmpty {
                        try watermarks.markDirtyToMD(rowID: target.id.rawValue, revision: rev, dirty: true, relPath: relPath)
                        writeResults.append(.deferredMissingFile(rowID: target.id, expectedPath: relPath))
                    } else {
                        try watermarks.markDirtyToMD(rowID: target.id.rawValue, revision: rev, dirty: false, relPath: "")
                        writeResults.append(.skippedNoSourceFile(rowID: target.id))
                    }
                } catch {
                    errors.append("\(target.id.rawValue): \(error.localizedDescription)")
                }
                continue
            }
            do {
                let res = try MTableToMDWriter.writeRow(
                    rowID: target.id,
                    rawCells: target.cells,
                    revision: rev,
                    vaultRootURL: vaultRootURL,
                    watermarks: watermarks,
                    idIndex: idIndex,
                    updatedKeys: updatedYAMLKeys.isEmpty ? nil : updatedYAMLKeys
                )
                writeResults.append(res)
            } catch {
                errors.append("\(target.id.rawValue): \(error.localizedDescription)")
            }
        }

        return BatchRowEditReport(
            revision: rev,
            updatedRowCount: mergedTargets.count,
            skippedRowIDs: skippedRowIDs,
            writeResults: writeResults,
            errors: errors
        )
    }

    /// Deletes rows via a single atomic WAL commit, cleans sync watermarks, optionally promotes unselected children to root,
    /// and optionally moves linked `.md` files to the system Trash (preserving files when `trashLinkedMarkdown == false`).
    public func deleteRows(
        rowIDs: [RowID],
        promoteChildrenToRoot: Bool = true,
        trashLinkedMarkdown: Bool = false
    ) async throws -> DeleteRowsReport {
        let uniqueIDs = Self.deduplicated(rowIDs)
        let currentRows = LegacyPackageReader.snapshotRows(await store.snapshot)
        let rowsByID = Dictionary(uniqueKeysWithValues: currentRows.map { ($0.id, $0) })
        let targets = uniqueIDs.compactMap { rowsByID[$0] }
        guard !targets.isEmpty else {
            let rev = await store.snapshot.token.revision
            return DeleteRowsReport(revision: rev, deletedRowIDs: [])
        }

        let deletedIDSet = Set(targets.map(\.id))
        var targetTokens = Set<String>()
        for row in targets {
            targetTokens.insert(row.id.rawValue)
            if let uid = (row.rawCells[FocalMTableColumns.uid] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty {
                targetTokens.insert(uid)
            }
        }

        var ops: [WALOperation] = []
        var promotedChildren: [(id: RowID, cells: [ColumnID: String?])] = []
        if promoteChildrenToRoot {
            for row in currentRows where !deletedIDSet.contains(row.id) {
                let parentToken = ((row.rawCells[FocalMTableColumns.parentID] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !parentToken.isEmpty && targetTokens.contains(parentToken) {
                    var nextCells = row.rawCells
                    nextCells[FocalMTableColumns.parentID] = nil
                    ops.append(.updateCell(rowID: row.id, columnID: FocalMTableColumns.parentID, rawValue: nil))
                    promotedChildren.append((id: row.id, cells: nextCells))
                }
            }
        }
        for target in targets {
            ops.append(.deleteRow(rowID: target.id))
        }

        let rev = try await store.appendBatchAndCommit(operations: ops).revision
        var errors: [String] = []
        for child in promotedChildren {
            do {
                _ = try MTableToMDWriter.writeRow(
                    rowID: child.id, rawCells: child.cells, revision: rev,
                    vaultRootURL: vaultRootURL, watermarks: watermarks, idIndex: idIndex, updatedKeys: ["parent_id"]
                )
            } catch {
                errors.append("\(child.id.rawValue): \(error.localizedDescription)")
            }
        }

        let fm = FileManager.default
        var trashed: [String] = []
        var retained: [String] = []
        var missingOrRejected: [String] = []
        for target in targets {
            try? watermarks.delete(rowID: target.id.rawValue)
            let rawSource = ((target.rawCells[FocalMTableColumns.sourceMD] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawSource.isEmpty else { continue }
            let recordID = ((target.rawCells[FocalMTableColumns.uid] ?? nil) ?? target.id.rawValue)
            let resolved = FocalPathResolver.resolve(
                rawSource, recordID: recordID, vaultRootURL: vaultRootURL,
                idIndex: idIndex, fileManager: fm, triggerICloudDownload: false
            )
            switch resolved {
            case .resolved(let fileURL, _, _):
                let rel = MDToMTableIngestor.relativePath(of: fileURL, vaultRootURL: vaultRootURL)
                if trashLinkedMarkdown {
                    do {
                        try fm.trashItem(at: fileURL, resultingItemURL: nil)
                        trashed.append(rel)
                    } catch {
                        errors.append("\(rel): \(error.localizedDescription)")
                    }
                } else {
                    retained.append(rel)
                }
            case .empty:
                continue
            case .icloudDownloading(let url, _), .missing(let url):
                missingOrRejected.append(MDToMTableIngestor.relativePath(of: url, vaultRootURL: vaultRootURL))
            case .rejectedPathEscape(let raw):
                missingOrRejected.append(raw)
            }
        }

        return DeleteRowsReport(
            revision: rev,
            deletedRowIDs: targets.map(\.id),
            promotedChildRowIDs: promotedChildren.map(\.id),
            trashedMarkdownPaths: trashed,
            retainedMarkdownPaths: retained,
            missingOrRejectedPaths: missingOrRejected,
            errors: errors
        )
    }

    private static func deduplicated(_ rowIDs: [RowID]) -> [RowID] {
        var seen = Set<RowID>()
        var result: [RowID] = []
        for id in rowIDs where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }
}
