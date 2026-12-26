import CryptoKit
import Foundation
import MTableKernel
import SQLite3

/// Persisted bidirectional sync watermark for a single Focal task row.
public struct VaultSyncWatermarkRecord: Sendable, Equatable {
    public let rowID: String
    public var relPath: String
    public var lastYAMLSHA256: String
    public var lastMTableRev: UInt64
    public var lastMDMtimeNS: Int64
    public var lastMDInode: UInt64
    public var dirtyToMD: Bool

    public init(
        rowID: String,
        relPath: String = "",
        lastYAMLSHA256: String = "",
        lastMTableRev: UInt64 = 0,
        lastMDMtimeNS: Int64 = 0,
        lastMDInode: UInt64 = 0,
        dirtyToMD: Bool = false
    ) {
        self.rowID = rowID
        self.relPath = EntityAndPathFieldCodec.normalizePath(relPath)
        self.lastYAMLSHA256 = lastYAMLSHA256
        self.lastMTableRev = lastMTableRev
        self.lastMDMtimeNS = lastMDMtimeNS
        self.lastMDInode = lastMDInode
        self.dirtyToMD = dirtyToMD
    }
}

/// Errors emitted by `VaultSyncWatermarkStore`.
public enum VaultSyncWatermarkError: Error, Sendable {
    case openFailed(path: String, message: String)
    case prepareFailed(message: String)
    case executeFailed(message: String)
}

/// Device-local SQLite watermark store kept strictly outside `.mtable` via `SidecarLocationPolicy`.
public final class VaultSyncWatermarkStore: @unchecked Sendable {
    public let databaseURL: URL
    private let lock = NSLock()
    private var db: OpaquePointer?
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public convenience init(
        vaultRootURL: URL,
        sidecarPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy()
    ) throws {
        try self.init(databaseURL: sidecarPolicy.syncWatermarkDatabaseURL(for: vaultRootURL))
    }

    public init(databaseURL: URL) throws {
        let stdURL = databaseURL.standardizedFileURL
        self.databaseURL = stdURL
        try FileManager.default.createDirectory(
            at: stdURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(stdURL.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if let handle { sqlite3_close(handle) }
            throw VaultSyncWatermarkError.openFailed(path: stdURL.path, message: msg)
        }
        self.db = handle
        try bootstrapSchema()
    }

    deinit {
        lock.withLock {
            if let db { sqlite3_close(db) }
            self.db = nil
        }
    }

    private func bootstrapSchema() throws {
        try executeSQL("PRAGMA journal_mode=WAL;")
        try executeSQL("PRAGMA synchronous=NORMAL;")
        try executeSQL("""
            CREATE TABLE IF NOT EXISTS sync_watermarks (
                row_id TEXT PRIMARY KEY,
                rel_path TEXT NOT NULL DEFAULT '',
                last_yaml_sha256 TEXT NOT NULL DEFAULT '',
                last_mtable_rev INTEGER NOT NULL DEFAULT 0,
                last_md_mtime_ns INTEGER NOT NULL DEFAULT 0,
                last_md_inode INTEGER NOT NULL DEFAULT 0,
                dirty_to_md INTEGER NOT NULL DEFAULT 0
            );
            """)
        try executeSQL("CREATE INDEX IF NOT EXISTS idx_sync_wm_rel_path ON sync_watermarks(rel_path);")
        try executeSQL("CREATE INDEX IF NOT EXISTS idx_sync_wm_inode ON sync_watermarks(last_md_inode);")
    }

    private func executeSQL(_ sql: String) throws {
        try lock.withLock {
            guard let db else { throw VaultSyncWatermarkError.executeFailed(message: "database closed") }
            var errMsg: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
            if rc != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
                sqlite3_free(errMsg)
                throw VaultSyncWatermarkError.executeFailed(message: message)
            }
        }
    }

    public func record(forRowID rowID: String) throws -> VaultSyncWatermarkRecord? {
        try queryOne(
            "SELECT row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md FROM sync_watermarks WHERE row_id = ? LIMIT 1;",
            bind: { stmt in sqlite3_bind_text(stmt, 1, rowID, -1, Self.sqliteTransient) }
        )
    }

    public func record(forRelPath relPath: String) throws -> VaultSyncWatermarkRecord? {
        let norm = EntityAndPathFieldCodec.normalizePath(relPath)
        guard !norm.isEmpty else { return nil }
        return try queryOne(
            "SELECT row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md FROM sync_watermarks WHERE rel_path = ? LIMIT 1;",
            bind: { stmt in sqlite3_bind_text(stmt, 1, norm, -1, Self.sqliteTransient) }
        )
    }

    public func record(forInode inode: UInt64) throws -> VaultSyncWatermarkRecord? {
        guard inode > 0 else { return nil }
        return try queryOne(
            "SELECT row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md FROM sync_watermarks WHERE last_md_inode = ? LIMIT 1;",
            bind: { stmt in sqlite3_bind_int64(stmt, 1, Int64(bitPattern: inode)) }
        )
    }

    public func dirtyRecords() throws -> [VaultSyncWatermarkRecord] {
        try queryAll(
            "SELECT row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md FROM sync_watermarks WHERE dirty_to_md = 1 ORDER BY row_id;"
        )
    }

    public func allRecords() throws -> [VaultSyncWatermarkRecord] {
        try queryAll(
            "SELECT row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md FROM sync_watermarks ORDER BY row_id;"
        )
    }

    public func upsert(_ record: VaultSyncWatermarkRecord) throws {
        try lock.withLock {
            guard let db else { throw VaultSyncWatermarkError.executeFailed(message: "database closed") }
            let sql = """
                INSERT INTO sync_watermarks (
                    row_id, rel_path, last_yaml_sha256, last_mtable_rev, last_md_mtime_ns, last_md_inode, dirty_to_md
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(row_id) DO UPDATE SET
                    rel_path = excluded.rel_path,
                    last_yaml_sha256 = excluded.last_yaml_sha256,
                    last_mtable_rev = excluded.last_mtable_rev,
                    last_md_mtime_ns = excluded.last_md_mtime_ns,
                    last_md_inode = excluded.last_md_inode,
                    dirty_to_md = excluded.dirty_to_md;
                """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw VaultSyncWatermarkError.prepareFailed(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, record.rowID, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, record.relPath, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 3, record.lastYAMLSHA256, -1, Self.sqliteTransient)
            sqlite3_bind_int64(stmt, 4, Int64(bitPattern: record.lastMTableRev))
            sqlite3_bind_int64(stmt, 5, record.lastMDMtimeNS)
            sqlite3_bind_int64(stmt, 6, Int64(bitPattern: record.lastMDInode))
            sqlite3_bind_int(stmt, 7, record.dirtyToMD ? 1 : 0)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw VaultSyncWatermarkError.executeFailed(message: String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func markDirtyToMD(rowID: String, revision: UInt64, dirty: Bool, relPath: String? = nil) throws {
        var current = try record(forRowID: rowID) ?? VaultSyncWatermarkRecord(rowID: rowID)
        current.lastMTableRev = revision
        current.dirtyToMD = dirty
        if let relPath { current.relPath = EntityAndPathFieldCodec.normalizePath(relPath) }
        try upsert(current)
    }

    public func delete(rowID: String) throws {
        try lock.withLock {
            guard let db else { throw VaultSyncWatermarkError.executeFailed(message: "database closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM sync_watermarks WHERE row_id = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw VaultSyncWatermarkError.prepareFailed(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, rowID, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw VaultSyncWatermarkError.executeFailed(message: String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private func queryOne(_ sql: String, bind: (OpaquePointer) -> Void) throws -> VaultSyncWatermarkRecord? {
        try lock.withLock {
            guard let db else { throw VaultSyncWatermarkError.executeFailed(message: "database closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw VaultSyncWatermarkError.prepareFailed(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bind(stmt)
            return sqlite3_step(stmt) == SQLITE_ROW ? Self.decodeRow(stmt) : nil
        }
    }

    private func queryAll(_ sql: String) throws -> [VaultSyncWatermarkRecord] {
        try lock.withLock {
            guard let db else { throw VaultSyncWatermarkError.executeFailed(message: "database closed") }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw VaultSyncWatermarkError.prepareFailed(message: String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            var rows: [VaultSyncWatermarkRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                rows.append(Self.decodeRow(stmt))
            }
            return rows
        }
    }

    private static func decodeRow(_ stmt: OpaquePointer) -> VaultSyncWatermarkRecord {
        VaultSyncWatermarkRecord(
            rowID: columnText(stmt, 0),
            relPath: columnText(stmt, 1),
            lastYAMLSHA256: columnText(stmt, 2),
            lastMTableRev: UInt64(bitPattern: sqlite3_column_int64(stmt, 3)),
            lastMDMtimeNS: sqlite3_column_int64(stmt, 4),
            lastMDInode: UInt64(bitPattern: sqlite3_column_int64(stmt, 5)),
            dirtyToMD: sqlite3_column_int(stmt, 6) != 0
        )
    }

    private static func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(stmt, index).map { String(cString: $0) } ?? ""
    }

    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func fileMetadata(at url: URL) -> (mtimeNS: Int64, inode: UInt64)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        return (mtimeNS: Int64(mtime * 1_000_000_000.0), inode: inode)
    }
}
