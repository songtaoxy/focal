import Foundation
import FocalCore
import MTableKernel

/// Outcome of ingesting a single Markdown file into `focal.mtable`.
public enum MDToMTableIngestResult: Sendable, Equatable {
    case skippedPlainNote
    case skippedUnchangedYAML(rowID: RowID, relPath: String)
    case skippedConflictTableWins(rowID: RowID, relPath: String)
    case inserted(rowID: RowID, relPath: String)
    case updated(rowID: RowID, relPath: String, changedColumns: Int)
    case moved(rowID: RowID, fromPath: String?, toPath: String)
}

/// Summary of a batch scan/ingest pass across a Vault.
public struct MDToMTableBatchReport: Sendable, Equatable {
    public var scannedCount = 0
    public var skippedPlainCount = 0
    public var skippedUnchangedCount = 0
    public var skippedConflictCount = 0
    public var insertedCount = 0
    public var updatedCount = 0
    public var movedCount = 0
    public var errors: [String] = []
    public init() {}
}

/// Byte-accurate YAML frontmatter block split shared by ingestor and writer.
struct RawFrontmatterBlock: Sendable, Equatable {
    let bomBytes: Data
    let headerBytes: Data
    let tailBytes: Data
}

/// Scenario 1 ingestor: `.md` -> `focal.mtable` with 1KB sniffing, YAML-SHA short-circuit, and inode+id move tracking.
public enum MDToMTableIngestor {
    static func splitFrontmatterBytes(_ data: Data) -> RawFrontmatterBlock? {
        let bytes = [UInt8](data)
        let n = bytes.count
        let bomEnd = (n >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) ? 3 : 0
        guard n - bomEnd >= 4,
              bytes[bomEnd] == 0x2D, bytes[bomEnd + 1] == 0x2D, bytes[bomEnd + 2] == 0x2D,
              (bytes[bomEnd + 3] == 0x0A || (n - bomEnd >= 5 && bytes[bomEnd + 3] == 0x0D && bytes[bomEnd + 4] == 0x0A)) else {
            return nil
        }
        var cursor = bomEnd + (bytes[bomEnd + 3] == 0x0D ? 5 : 4)
        while cursor < n {
            var lineEnd = cursor
            while lineEnd < n && bytes[lineEnd] != 0x0A { lineEnd += 1 }
            let contentEnd = (lineEnd > cursor && bytes[lineEnd - 1] == 0x0D) ? lineEnd - 1 : lineEnd
            if contentEnd - cursor == 3,
               bytes[cursor] == 0x2D, bytes[cursor + 1] == 0x2D, bytes[cursor + 2] == 0x2D {
                let headerEnd = min(n, lineEnd + 1)
                return RawFrontmatterBlock(
                    bomBytes: Data(bytes[0..<bomEnd]),
                    headerBytes: Data(bytes[bomEnd..<headerEnd]),
                    tailBytes: Data(bytes[headerEnd..<n])
                )
            }
            cursor = lineEnd + 1
        }
        return nil
    }

    public static func ingestFile(
        at fileURL: URL,
        vaultRootURL: URL,
        store: PackageStore,
        watermarks: VaultSyncWatermarkStore,
        idIndex: FocalIDPrefixIndex? = nil
    ) async throws -> MDToMTableIngestResult {
        let stdURL = fileURL.standardizedFileURL
        let relPath = relativePath(of: stdURL, vaultRootURL: vaultRootURL)
        // Gate 1: zero-copy 1KB POSIX pread sniffer skips non-task notes without full read or WAL writes.
        guard RecordHeaderSniffer.sniffV2(url: stdURL) != nil else { return .skippedPlainNote }

        let fileMeta = VaultSyncWatermarkStore.fileMetadata(at: stdURL)
        let rawData = try Data(contentsOf: stdURL)
        guard let block = splitFrontmatterBytes(rawData) else { return .skippedPlainNote }
        let yamlSHA = VaultSyncWatermarkStore.sha256Hex(of: block.headerBytes)

        // Fast-path echo & body-edit short-circuit using cached watermark before full YAML parsing.
        if let wm = try watermarks.record(forRelPath: relPath), wm.lastYAMLSHA256 == yamlSHA {
            if let fileMeta, (wm.lastMDMtimeNS != fileMeta.mtimeNS || wm.lastMDInode != fileMeta.inode) {
                var next = wm
                next.lastMDMtimeNS = fileMeta.mtimeNS
                next.lastMDInode = fileMeta.inode
                try watermarks.upsert(next)
            }
            return .skippedUnchangedYAML(rowID: RowID(wm.rowID), relPath: relPath)
        }

        // Fast-path inode move check when file path changed without touching YAML bytes.
        if let inode = fileMeta?.inode, inode > 0,
           let wm = try watermarks.record(forInode: inode),
           wm.lastYAMLSHA256 == yamlSHA,
           wm.relPath != relPath {
            let rowID = RowID(wm.rowID)
            let rev = try await updateSourcePathOnly(store: store, rowID: rowID, relPath: relPath)
            var next = wm
            let oldPath = wm.relPath.isEmpty ? nil : wm.relPath
            next.relPath = relPath
            next.lastMTableRev = rev
            next.lastMDMtimeNS = fileMeta?.mtimeNS ?? 0
            next.lastMDInode = inode
            try watermarks.upsert(next)
            idIndex?.register(id: rowID.rawValue, url: stdURL)
            return .moved(rowID: rowID, fromPath: oldPath, toPath: relPath)
        }

        guard let yaml = V3VaultToMTableMigrator.parseFrontmatterDictionary(rawData) else {
            return .skippedPlainNote
        }

        let snapshotRows = LegacyPackageReader.snapshotRows(await store.snapshot)
        let rowByID = Dictionary(uniqueKeysWithValues: snapshotRows.map { ($0.id.rawValue, $0) })
        let matchedRowID = resolveRowID(yaml: yaml, relPath: relPath, inode: fileMeta?.inode ?? 0, rowByID: rowByID, watermarks: watermarks)

        let existingWM = try watermarks.record(forRowID: matchedRowID.rawValue)
        let currentRow = rowByID[matchedRowID.rawValue]
        let prevPath = existingWM?.relPath.isEmpty == false ? existingWM?.relPath : (currentRow?.rawCells[FocalMTableColumns.sourceMD] ?? nil)

        // Conflict convergence: when `.mtable` holds unflushed dirty edits, table structured fields win.
        if let existingWM, existingWM.dirtyToMD {
            if prevPath != relPath, currentRow != nil {
                let rev = try await updateSourcePathOnly(store: store, rowID: matchedRowID, relPath: relPath)
                var next = existingWM
                next.relPath = relPath
                next.lastMTableRev = rev
                next.lastMDMtimeNS = fileMeta?.mtimeNS ?? next.lastMDMtimeNS
                next.lastMDInode = fileMeta?.inode ?? next.lastMDInode
                try watermarks.upsert(next)
                idIndex?.register(id: matchedRowID.rawValue, url: stdURL)
                return .moved(rowID: matchedRowID, fromPath: prevPath, toPath: relPath)
            }
            return .skippedConflictTableWins(rowID: matchedRowID, relPath: relPath)
        }

        // Same YAML SHA after ID/inode lookup (e.g. moved across directories and watermark matched via ID).
        if let existingWM, existingWM.lastYAMLSHA256 == yamlSHA {
            if prevPath != relPath {
                let rev = try await updateSourcePathOnly(store: store, rowID: matchedRowID, relPath: relPath)
                var next = existingWM
                next.relPath = relPath
                next.lastMTableRev = rev
                next.lastMDMtimeNS = fileMeta?.mtimeNS ?? 0
                next.lastMDInode = fileMeta?.inode ?? 0
                try watermarks.upsert(next)
                idIndex?.register(id: matchedRowID.rawValue, url: stdURL)
                return .moved(rowID: matchedRowID, fromPath: prevPath, toPath: relPath)
            }
            return .skippedUnchangedYAML(rowID: matchedRowID, relPath: relPath)
        }

        let mapped = FocalYAMLRowMapper.yamlToRow(yaml, sourceMarkdownPath: relPath, fallbackRowID: matchedRowID)
        let currentRev = await store.snapshot.token.revision
        if let currentRow {
            var ops: [WALOperation] = []
            for (colID, nextVal) in mapped.rawCells {
                if (currentRow.rawCells[colID] ?? nil) != nextVal {
                    ops.append(.updateCell(rowID: matchedRowID, columnID: colID, rawValue: nextVal))
                }
            }
            let nextRev = ops.isEmpty ? currentRev : try await store.appendBatchAndCommit(operations: ops).revision
            try watermarks.upsert(VaultSyncWatermarkRecord(
                rowID: matchedRowID.rawValue, relPath: relPath, lastYAMLSHA256: yamlSHA,
                lastMTableRev: nextRev, lastMDMtimeNS: fileMeta?.mtimeNS ?? 0,
                lastMDInode: fileMeta?.inode ?? 0, dirtyToMD: false
            ))
            idIndex?.register(id: matchedRowID.rawValue, url: stdURL)
            if ops.isEmpty { return .skippedUnchangedYAML(rowID: matchedRowID, relPath: relPath) }
            if ops.count == 1, case .updateCell(_, FocalMTableColumns.sourceMD, _) = ops[0] {
                return .moved(rowID: matchedRowID, fromPath: prevPath, toPath: relPath)
            }
            return .updated(rowID: matchedRowID, relPath: relPath, changedColumns: ops.count)
        } else {
            let outcome = try await store.appendAndCommit(operation: .insertRow(rowID: matchedRowID, rawCells: mapped.rawCells, atIndex: nil))
            try watermarks.upsert(VaultSyncWatermarkRecord(
                rowID: matchedRowID.rawValue, relPath: relPath, lastYAMLSHA256: yamlSHA,
                lastMTableRev: outcome.revision, lastMDMtimeNS: fileMeta?.mtimeNS ?? 0,
                lastMDInode: fileMeta?.inode ?? 0, dirtyToMD: false
            ))
            idIndex?.register(id: matchedRowID.rawValue, url: stdURL)
            return .inserted(rowID: matchedRowID, relPath: relPath)
        }
    }

    private static func resolveRowID(
        yaml: [String: String], relPath: String, inode: UInt64,
        rowByID: [String: (id: RowID, rawCells: [ColumnID: String?])],
        watermarks: VaultSyncWatermarkStore
    ) -> RowID {
        if let rawID = yaml["id"]?.trimmingCharacters(in: .whitespacesAndNewlines), !rawID.isEmpty {
            return RowID(rawID)
        }
        if inode > 0, let wm = try? watermarks.record(forInode: inode) {
            return RowID(wm.rowID)
        }
        if let wm = try? watermarks.record(forRelPath: relPath) {
            return RowID(wm.rowID)
        }
        if let hit = rowByID.values.first(where: { ($0.rawCells[FocalMTableColumns.sourceMD] ?? nil) == relPath }) {
            return hit.id
        }
        return RowID(UniqueIDGenerator.shared.nextID(prefix: "TSK"))
    }

    private static func updateSourcePathOnly(store: PackageStore, rowID: RowID, relPath: String) async throws -> UInt64 {
        let outcome = try await store.appendAndCommit(
            operation: .updateCell(rowID: rowID, columnID: FocalMTableColumns.sourceMD, rawValue: relPath)
        )
        return outcome.revision
    }

    static func relativePath(of url: URL, vaultRootURL: URL) -> String {
        let root = vaultRootURL.standardizedFileURL.path
        let target = url.standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return EntityAndPathFieldCodec.normalizePath(target.hasPrefix(prefix) ? String(target.dropFirst(prefix.count)) : url.lastPathComponent)
    }
}
