import Foundation
import SQLite3

/// Errors raised by the native C SQLite3 storage engine.
public enum SQLiteError: Error, Sendable, Equatable, CustomStringConvertible {
    case openFailed(path: String, code: Int32, message: String)
    case prepareFailed(sql: String, code: Int32, message: String)
    case executionFailed(context: String, code: Int32, message: String)
    case bindFailed(index: Int32, code: Int32, message: String)
    case invalidState(String)

    public var description: String {
        switch self {
        case let .openFailed(path, code, message):
            return "SQLite open failed (\(path)) [\(code)]: \(message)"
        case let .prepareFailed(sql, code, message):
            return "SQLite prepare failed [\(code)]: \(message) | SQL: \(sql)"
        case let .executionFailed(context, code, message):
            return "SQLite execution failed (\(context)) [\(code)]: \(message)"
        case let .bindFailed(index, code, message):
            return "SQLite bind failed at \(index) [\(code)]: \(message)"
        case let .invalidState(reason):
            return "SQLite invalid state: \(reason)"
        }
    }
}

/// Bindable parameter value for prepared statements.
public enum SQLiteBindValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
}

/// Connection tuning parameters matching CHARTER.md §3 SLOs.
public struct SQLitePragmaConfig: Sendable, Equatable {
    public let mmapSizeBytes: Int64
    public let cacheSizeKiB: Int32
    public let busyTimeoutMs: Int32

    public static let standard = SQLitePragmaConfig(
        mmapSizeBytes: 268_435_456, // 256 MiB
        cacheSizeKiB: -32_000,      // ~32 MiB page cache
        busyTimeoutMs: 5_000
    )

    public init(mmapSizeBytes: Int64, cacheSizeKiB: Int32, busyTimeoutMs: Int32) {
        self.mmapSizeBytes = mmapSizeBytes
        self.cacheSizeKiB = cacheSizeKiB
        self.busyTimeoutMs = busyTimeoutMs
    }
}

/// Thin native C SQLite3 connection wrapper (zero external deps).
/// Must only be accessed from its owning actor.
final class SQLiteConnection {
    static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private(set) var handle: OpaquePointer?
    let path: String
    let isReadOnly: Bool

    init(
        path: String,
        readOnly: Bool,
        pragmas: SQLitePragmaConfig = .standard
    ) throws {
        self.path = path
        self.isReadOnly = readOnly

        if !readOnly && path != ":memory:" {
            let parentURL = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        }

        let flags: Int32 = readOnly
            ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let opened = db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            if let db { sqlite3_close_v2(db) }
            throw SQLiteError.openFailed(path: path, code: rc, message: msg)
        }

        self.handle = opened
        do {
            try applyPragmas(pragmas, readOnly: readOnly)
        } catch {
            sqlite3_close_v2(opened)
            self.handle = nil
            throw error
        }
    }

    deinit {
        close()
    }

    func close() {
        if let db = handle {
            sqlite3_close_v2(db)
            handle = nil
        }
    }

    func requireHandle() throws -> OpaquePointer {
        guard let db = handle else {
            throw SQLiteError.invalidState("SQLite connection is closed (\(path))")
        }
        return db
    }

    func lastErrorMessage() -> String {
        guard let db = handle else { return "connection closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    func lastErrorCode() -> Int32 {
        guard let db = handle else { return SQLITE_MISUSE }
        return sqlite3_errcode(db)
    }

    func execute(_ sql: String) throws {
        let db = try requireHandle()
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { ptr -> String in
                defer { sqlite3_free(ptr) }
                return String(cString: ptr)
            } ?? lastErrorMessage()
            throw SQLiteError.executionFailed(context: sql, code: rc, message: msg)
        }
    }

    func querySingleInt64(_ sql: String) throws -> Int64 {
        let db = try requireHandle()
        var stmt: OpaquePointer?
        let prepRC = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRC == SQLITE_OK, let compiled = stmt else {
            throw SQLiteError.prepareFailed(sql: sql, code: prepRC, message: lastErrorMessage())
        }
        defer { sqlite3_finalize(compiled) }
        let stepRC = sqlite3_step(compiled)
        guard stepRC == SQLITE_ROW else {
            throw SQLiteError.executionFailed(context: sql, code: stepRC, message: lastErrorMessage())
        }
        return sqlite3_column_int64(compiled, 0)
    }

    func inTransaction<T>(_ mode: String = "IMMEDIATE", _ body: () throws -> T) throws -> T {
        try execute("BEGIN \(mode);")
        do {
            let result = try body()
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func applyPragmas(_ config: SQLitePragmaConfig, readOnly: Bool) throws {
        sqlite3_busy_timeout(try requireHandle(), config.busyTimeoutMs)
        if !readOnly {
            if path != ":memory:" {
                try execute("PRAGMA journal_mode = WAL;")
            }
            try execute("PRAGMA synchronous = NORMAL;")
            try execute("PRAGMA foreign_keys = ON;")
        } else {
            try execute("PRAGMA query_only = ON;")
        }
        try execute("PRAGMA temp_store = MEMORY;")
        try execute("PRAGMA mmap_size = \(config.mmapSizeBytes);")
        try execute("PRAGMA cache_size = \(config.cacheSizeKiB);")
    }

    static func bind(_ value: SQLiteBindValue, at index: Int32, to stmt: OpaquePointer, db: OpaquePointer) throws {
        let rc: Int32
        switch value {
        case .null:
            rc = sqlite3_bind_null(stmt, index)
        case let .int(v):
            rc = sqlite3_bind_int64(stmt, index, v)
        case let .double(v):
            rc = sqlite3_bind_double(stmt, index, v)
        case let .text(v):
            rc = v.withCString { cStr in
                sqlite3_bind_text(stmt, index, cStr, -1, Self.transientDestructor)
            }
        }
        guard rc == SQLITE_OK else {
            throw SQLiteError.bindFailed(index: index, code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
    }

    static func columnString(_ stmt: OpaquePointer, at col: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, col) else { return "" }
        let len = Int(sqlite3_column_bytes(stmt, col))
        return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
    }

    static func columnOptionalString(_ stmt: OpaquePointer, at col: Int32) -> String? {
        guard sqlite3_column_type(stmt, col) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, col) else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, col))
        return String(decoding: UnsafeBufferPointer(start: ptr, count: len), as: UTF8.self)
    }

    static func columnOptionalInt(_ stmt: OpaquePointer, at col: Int32) -> Int? {
        guard sqlite3_column_type(stmt, col) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(stmt, col))
    }
}
