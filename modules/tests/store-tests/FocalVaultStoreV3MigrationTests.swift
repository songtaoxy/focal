import Foundation
import SQLite3
import Testing
@testable import FocalCore

@Suite("Focal Vault Store V3 Migration Tests")
struct FocalVaultStoreV3MigrationTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-vault-v3-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func tableColumns(dbPath: String, table: String) throws -> Set<String> {
        let conn = try SQLiteConnection(path: dbPath, readOnly: true)
        defer { conn.close() }
        let cache = PreparedStmtCache(connection: conn)
        return try cache.withStatement("PRAGMA table_info(\(table));") { stmt, _ in
            var cols: Set<String> = []
            while sqlite3_step(stmt) == SQLITE_ROW { cols.insert(SQLiteConnection.columnString(stmt, at: 1)) }
            return cols
        }
    }

    private static func tableExists(dbPath: String, name: String) throws -> Bool {
        let conn = try SQLiteConnection(path: dbPath, readOnly: true)
        defer { conn.close() }
        let cache = PreparedStmtCache(connection: conn)
        return try cache.withStatement(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;"
        ) { stmt, db in
            try SQLiteConnection.bind(.text(name), at: 1, to: stmt, db: db)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    @Test("Schema migrates cleanly from V2 to V3 with tables, columns, and idempotency")
    func migrateFromV2ToV3() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("v2.sqlite")

        do {
            let conn = try SQLiteConnection(path: dbURL.path, readOnly: false)
            defer { conn.close() }
            try conn.execute("""
                CREATE TABLE schema_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                CREATE TABLE projects (
                    project_path TEXT PRIMARY KEY NOT NULL, area TEXT NOT NULL, slug TEXT NOT NULL,
                    title TEXT NOT NULL, frontmatter_json TEXT NOT NULL DEFAULT '',
                    raw_frontmatter TEXT NOT NULL DEFAULT '', line_ending TEXT NOT NULL DEFAULT 'lf',
                    file_mtime REAL NOT NULL, content_hash TEXT NOT NULL, line_count INTEGER NOT NULL DEFAULT 0,
                    parent_path TEXT, depth INTEGER NOT NULL DEFAULT 0, order_key TEXT NOT NULL DEFAULT 'a0',
                    has_meta_file INTEGER NOT NULL DEFAULT 1, meta_mtime REAL NOT NULL DEFAULT 0,
                    status TEXT NOT NULL DEFAULT 'active', icon TEXT
                );
                CREATE TABLE tasks (
                    anchor_id TEXT PRIMARY KEY NOT NULL, project_path TEXT NOT NULL,
                    section TEXT NOT NULL DEFAULT '', line_number INTEGER NOT NULL,
                    indent_level INTEGER NOT NULL DEFAULT 0, parent_anchor_id TEXT,
                    is_leaf INTEGER NOT NULL DEFAULT 1, leaf_done INTEGER NOT NULL DEFAULT 0,
                    leaf_est INTEGER NOT NULL DEFAULT 0, leaf_act INTEGER NOT NULL DEFAULT 0,
                    status TEXT NOT NULL, title TEXT NOT NULL, notes_json TEXT NOT NULL DEFAULT '',
                    priority TEXT, priority_rank INTEGER NOT NULL DEFAULT 99,
                    tags_text TEXT NOT NULL DEFAULT '', is_private INTEGER NOT NULL DEFAULT 0,
                    due TEXT, scheduled TEXT, done TEXT, remind TEXT,
                    est_minutes INTEGER, act_minutes INTEGER, recurrence TEXT,
                    custom_cols_json TEXT NOT NULL DEFAULT '', raw_line TEXT NOT NULL DEFAULT '',
                    file_path TEXT NOT NULL DEFAULT '', root_anchor_id TEXT,
                    tree_depth INTEGER NOT NULL DEFAULT 0, tree_path TEXT NOT NULL DEFAULT '',
                    order_key TEXT NOT NULL DEFAULT '1000', body_markdown TEXT NOT NULL DEFAULT '',
                    archived_from TEXT, is_archived INTEGER NOT NULL DEFAULT 0,
                    file_mtime REAL NOT NULL DEFAULT 0, content_hash TEXT NOT NULL DEFAULT ''
                );
                PRAGMA user_version = 2;
                """)
            try SchemaMigrations.migrateIfNeeded(connection: conn)
            try SchemaMigrations.migrateIfNeeded(connection: conn)
            #expect(try conn.querySingleInt64("PRAGMA user_version;") == 3)
        }

        #expect(try Self.tableExists(dbPath: dbURL.path, name: "vault_mounts"))
        #expect(try Self.tableExists(dbPath: dbURL.path, name: "ignored_files_cache"))
        let projectCols = try Self.tableColumns(dbPath: dbURL.path, table: "projects")
        let taskCols = try Self.tableColumns(dbPath: dbURL.path, table: "tasks")
        for required in ["project_id", "parent_project_id", "mount_id", "record_kind"] {
            #expect(projectCols.contains(required))
            #expect(taskCols.contains(required))
        }
    }
}
