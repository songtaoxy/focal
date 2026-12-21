import Foundation
import SQLite3

/// Per-connection cache of compiled `sqlite3_stmt` handles for zero-reparse hot paths.
/// Must only be accessed from its owning actor.
final class PreparedStmtCache {
    private let connection: SQLiteConnection
    private var statements: [String: OpaquePointer] = [:]
    private let maxEntries: Int

    init(connection: SQLiteConnection, maxEntries: Int = 64) {
        self.connection = connection
        self.maxEntries = maxEntries
    }

    deinit {
        clearAll()
    }

    var cachedCount: Int {
        statements.count
    }

    /// Acquires a cached prepared statement, resets it, executes `body`, and always resets before return.
    func withStatement<T>(_ sql: String, _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let db = try connection.requireHandle()
        let stmt = try acquire(sql: sql, db: db)
        defer {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        return try body(stmt, db)
    }

    /// Prepares (or reuses) a statement, binds positional parameters, and executes to completion.
    func run(_ sql: String, bindings: [SQLiteBindValue] = []) throws {
        try withStatement(sql) { stmt, db in
            for (offset, value) in bindings.enumerated() {
                try SQLiteConnection.bind(value, at: Int32(offset + 1), to: stmt, db: db)
            }
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE else {
                throw SQLiteError.executionFailed(
                    context: sql,
                    code: rc,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
        }
    }

    /// Binds positional parameters to a raw statement without clearing cached state.
    func bindAll(_ bindings: [SQLiteBindValue], to stmt: OpaquePointer, db: OpaquePointer) throws {
        for (offset, value) in bindings.enumerated() {
            try SQLiteConnection.bind(value, at: Int32(offset + 1), to: stmt, db: db)
        }
    }

    func clearAll() {
        for stmt in statements.values {
            sqlite3_finalize(stmt)
        }
        statements.removeAll(keepingCapacity: false)
    }

    private func acquire(sql: String, db: OpaquePointer) throws -> OpaquePointer {
        if let existing = statements[sql] {
            sqlite3_reset(existing)
            sqlite3_clear_bindings(existing)
            return existing
        }

        if statements.count >= maxEntries, let evictedKey = statements.keys.first,
           let evictedStmt = statements.removeValue(forKey: evictedKey) {
            sqlite3_finalize(evictedStmt)
        }

        var compiled: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &compiled, nil)
        guard rc == SQLITE_OK, let stmt = compiled else {
            throw SQLiteError.prepareFailed(
                sql: sql,
                code: rc,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        statements[sql] = stmt
        return stmt
    }
}
