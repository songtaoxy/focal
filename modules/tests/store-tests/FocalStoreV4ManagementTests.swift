import Foundation
import SQLite3
import Testing
@testable import FocalCore

@Suite("Focal Store V4 Management & Weighted Rollup Tests")
struct FocalStoreV4ManagementTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-store-v4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func makeStore(at dbPath: String) throws -> (SQLiteConnection, PathCStoreIndexer, SmartGridAggregator) {
        let conn = try SQLiteConnection(path: dbPath, readOnly: false)
        try SchemaMigrations.migrateIfNeeded(connection: conn)
        let cache = PreparedStmtCache(connection: conn)
        return (conn, PathCStoreIndexer(connection: conn, stmtCache: cache), SmartGridAggregator(connection: conn, stmtCache: cache))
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

    private static func indexNames(dbPath: String) throws -> Set<String> {
        let conn = try SQLiteConnection(path: dbPath, readOnly: true)
        defer { conn.close() }
        let cache = PreparedStmtCache(connection: conn)
        return try cache.withStatement("SELECT name FROM sqlite_master WHERE type = 'index';") { stmt, _ in
            var names: Set<String> = []
            while sqlite3_step(stmt) == SQLITE_ROW { names.insert(SQLiteConnection.columnString(stmt, at: 0)) }
            return names
        }
    }

    @Test("Schema migrates idempotently from V3 to V4 with native columns and covering indexes")
    func migrateFromV3ToV4() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbURL = dir.appendingPathComponent("v3.sqlite")

        do {
            let conn = try SQLiteConnection(path: dbURL.path, readOnly: false)
            defer { conn.close() }
        try conn.execute("""
            CREATE TABLE schema_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
            CREATE TABLE projects (project_path TEXT PRIMARY KEY NOT NULL, area TEXT NOT NULL, slug TEXT NOT NULL, title TEXT NOT NULL, frontmatter_json TEXT NOT NULL DEFAULT '', raw_frontmatter TEXT NOT NULL DEFAULT '', line_ending TEXT NOT NULL DEFAULT 'lf', file_mtime REAL NOT NULL, content_hash TEXT NOT NULL, line_count INTEGER NOT NULL DEFAULT 0, parent_path TEXT, depth INTEGER NOT NULL DEFAULT 0, order_key TEXT NOT NULL DEFAULT 'a0', has_meta_file INTEGER NOT NULL DEFAULT 1, meta_mtime REAL NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'active', icon TEXT, project_id TEXT, parent_project_id TEXT, mount_id TEXT, record_kind TEXT NOT NULL DEFAULT 'task');
            CREATE TABLE tasks (anchor_id TEXT PRIMARY KEY NOT NULL, project_path TEXT NOT NULL, section TEXT NOT NULL DEFAULT '', line_number INTEGER NOT NULL, indent_level INTEGER NOT NULL DEFAULT 0, parent_anchor_id TEXT, is_leaf INTEGER NOT NULL DEFAULT 1, leaf_done INTEGER NOT NULL DEFAULT 0, leaf_est INTEGER NOT NULL DEFAULT 0, leaf_act INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL, title TEXT NOT NULL, notes_json TEXT NOT NULL DEFAULT '', priority TEXT, priority_rank INTEGER NOT NULL DEFAULT 99, tags_text TEXT NOT NULL DEFAULT '', is_private INTEGER NOT NULL DEFAULT 0, due TEXT, scheduled TEXT, done TEXT, remind TEXT, est_minutes INTEGER, act_minutes INTEGER, recurrence TEXT, custom_cols_json TEXT NOT NULL DEFAULT '', raw_line TEXT NOT NULL DEFAULT '', file_path TEXT NOT NULL DEFAULT '', root_anchor_id TEXT, tree_depth INTEGER NOT NULL DEFAULT 0, tree_path TEXT NOT NULL DEFAULT '', order_key TEXT NOT NULL DEFAULT '1000', body_markdown TEXT NOT NULL DEFAULT '', archived_from TEXT, is_archived INTEGER NOT NULL DEFAULT 0, file_mtime REAL NOT NULL DEFAULT 0, content_hash TEXT NOT NULL DEFAULT '', project_id TEXT, parent_project_id TEXT, mount_id TEXT, record_kind TEXT NOT NULL DEFAULT 'task');
            PRAGMA user_version = 3;
            """)
            try SchemaMigrations.migrateIfNeeded(connection: conn)
            try SchemaMigrations.migrateIfNeeded(connection: conn)
            #expect(try conn.querySingleInt64("PRAGMA user_version;") == 4)
        }

        let taskCols = try Self.tableColumns(dbPath: dbURL.path, table: "tasks")
        for required in [
            "code", "task_type", "task_subtype", "owner", "progress", "progress_mode",
            "weight", "start_date", "actual_start", "rem_minutes", "milestone", "summary",
            "remark", "blocked_reason", "risk", "source", "external_ref", "management_json",
        ] {
            #expect(taskCols.contains(required), "Missing tasks column: \(required)")
        }

        let indexes = try Self.indexNames(dbPath: dbURL.path)
        for required in [
            "idx_tasks_code", "idx_tasks_rollup_owner", "idx_tasks_rollup_type",
            "idx_tasks_rollup_milestone", "idx_tasks_weighted_rollup", "idx_tasks_project_weighted",
        ] {
            #expect(indexes.contains(required), "Missing index: \(required)")
        }
    }

    @Test("Management fields round-trip natively with task_meta entries for members and depends_on")
    func roundTripManagementAndMeta() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbPath = dir.appendingPathComponent("roundtrip.sqlite").path
        let (conn, indexer, aggregator) = try Self.makeStore(at: dbPath)
        defer { conn.close() }

        let depID = AnchorID(rawValue: "d4e5f6")!
        let mainID = AnchorID(rawValue: "a1b2c3")!
        let plainID = AnchorID(rawValue: "g7h8j9")!
        let mgmt = TaskManagementMeta(
            code: "FCL-042", type: .feature, subtype: "store", progress: 65,
            progressMode: .manual, weight: 2.5, start: "2026-12-01", actualStart: "2026-12-02",
            remainingMinutes: 90, owner: "alice", members: ["bob", "carol"],
            reporter: "dave", reviewer: ["eve", "frank"], watchers: ["grace"],
            milestone: "M4", summary: "SQLite v4", remark: "Keep <=250 lines",
            dependsOn: [depID], blockedReason: "awaiting review", risk: .medium,
            source: "manual", externalRef: "GH-101", schemaVersion: 2
        )

        let docs = [
            TaskFileDocument(
                anchorID: mainID, filePath: "work/main.md", projectPath: "work/focal",
                status: .doing, title: "Upgrade store v4",
                meta: InlineMeta(priority: .p1, estimatedMinutes: 180, actualMinutes: 60, management: mgmt)
            ),
            TaskFileDocument(
                anchorID: plainID, filePath: "work/plain.md", projectPath: "work/focal",
                status: .todo, title: "Plain task",
                meta: InlineMeta(management: .empty)
            ),
        ]
        _ = try indexer.syncRecords(
            projects: [], documents: docs,
            mtimesByPath: ["work/main.md": 1, "work/plain.md": 1],
            hashesByPath: ["work/main.md": "h1", "work/plain.md": "h2"],
            beforeCommit: nil
        )

        let fetched = try aggregator.fetchTask(anchorID: mainID)
        #expect(fetched?.meta.management == mgmt)
        #expect(try aggregator.fetchTask(anchorID: plainID)?.meta.management == nil)

        let cache = PreparedStmtCache(connection: conn)
        let members = try cache.withStatement(
            "SELECT meta_value FROM task_meta WHERE anchor_id = ? AND meta_kind = 'member' ORDER BY meta_value;"
        ) { stmt, db in
            try SQLiteConnection.bind(.text(mainID.rawValue), at: 1, to: stmt, db: db)
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { out.append(SQLiteConnection.columnString(stmt, at: 0)) }
            return out
        }
        #expect(members == ["bob", "carol"])

        let deps = try cache.withStatement(
            "SELECT meta_value FROM task_meta WHERE anchor_id = ? AND meta_kind = 'depends_on';"
        ) { stmt, db in
            try SQLiteConnection.bind(.text(mainID.rawValue), at: 1, to: stmt, db: db)
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { out.append(SQLiteConnection.columnString(stmt, at: 0)) }
            return out
        }
        #expect(deps == [depID.rawValue])

        let nativeCheck = try cache.withStatement(
            "SELECT code, task_type, owner, progress, weight, milestone, risk, external_ref FROM tasks WHERE anchor_id = ?;"
        ) { stmt, db in
            try SQLiteConnection.bind(.text(mainID.rawValue), at: 1, to: stmt, db: db)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return ("", "", "", -1, -1.0, "", "", "") }
            return (
                SQLiteConnection.columnString(stmt, at: 0),
                SQLiteConnection.columnString(stmt, at: 1),
                SQLiteConnection.columnString(stmt, at: 2),
                Int(sqlite3_column_int64(stmt, 3)),
                sqlite3_column_double(stmt, 4),
                SQLiteConnection.columnString(stmt, at: 5),
                SQLiteConnection.columnString(stmt, at: 6),
                SQLiteConnection.columnString(stmt, at: 7)
            )
        }
        #expect(nativeCheck.0 == "FCL-042" && nativeCheck.1 == "feature" && nativeCheck.2 == "alice")
        #expect(nativeCheck.3 == 65 && nativeCheck.4 == 2.5)
        #expect(nativeCheck.5 == "M4" && nativeCheck.6 == "medium" && nativeCheck.7 == "GH-101")
    }

    @Test("Weighted rollup excludes parent nodes and canceled leaves while grouping by owner/type/milestone")
    func weightedRollupAndGrouping() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let dbPath = dir.appendingPathComponent("rollup.sqlite").path
        let (conn, indexer, aggregator) = try Self.makeStore(at: dbPath)
        defer { conn.close() }

        let parentID = AnchorID(rawValue: "a1b2c3")!
        let docs = [
            TaskFileDocument(anchorID: parentID, filePath: "p/parent.md", projectPath: "p/proj", status: .doing, title: "Parent epic",
                meta: InlineMeta(estimatedMinutes: 999, actualMinutes: 999, management: TaskManagementMeta(type: .epic, progress: 100, weight: 100, owner: "lead", milestone: "M1"))),
            TaskFileDocument(anchorID: AnchorID(rawValue: "d4e5f6")!, filePath: "p/a.md", projectPath: "p/proj", parentAnchorID: parentID, status: .todo, title: "Leaf A",
                meta: InlineMeta(estimatedMinutes: 30, actualMinutes: 10, management: TaskManagementMeta(type: .feature, progress: 20, weight: 1.0, owner: "alice", milestone: "M1"))),
            TaskFileDocument(anchorID: AnchorID(rawValue: "g7h8j9")!, filePath: "p/b.md", projectPath: "p/proj", parentAnchorID: parentID, status: .doing, title: "Leaf B",
                meta: InlineMeta(estimatedMinutes: 60, actualMinutes: 20, management: TaskManagementMeta(type: .bug, progress: 80, weight: 3.0, owner: "bob", milestone: "M1"))),
            TaskFileDocument(anchorID: AnchorID(rawValue: "k0m1n2")!, filePath: "p/c.md", projectPath: "p/proj", parentAnchorID: parentID, status: .done, title: "Leaf C",
                meta: InlineMeta(estimatedMinutes: 30, actualMinutes: 30)),
            TaskFileDocument(anchorID: AnchorID(rawValue: "p3q4r5")!, filePath: "p/d.md", projectPath: "p/proj", parentAnchorID: parentID, status: .canceled, title: "Leaf D canceled",
                meta: InlineMeta(estimatedMinutes: 15, actualMinutes: 5, management: TaskManagementMeta(type: .ops, progress: 0, weight: 10.0, owner: "carol", milestone: "M2"))),
        ]
        let mtimes = Dictionary(uniqueKeysWithValues: docs.map { ($0.filePath, 1.0) })
        let hashes = Dictionary(uniqueKeysWithValues: docs.map { ($0.filePath, $0.anchorID.rawValue) })
        _ = try indexer.syncRecords(projects: [], documents: docs, mtimesByPath: mtimes, hashesByPath: hashes, beforeCommit: nil)

        // Active leaves: A(w=1,p=20), B(w=3,p=80), C(done->w=1,p=100) => sum(w*p)=360, sum(w)=5 => 72%
        let (ownerGroups, total) = try aggregator.queryRollup(filter: .all, groupBy: .owner)
        #expect(total.totalCount == 5)
        #expect(total.leafCount == 4)
        #expect(total.activeLeafCount == 3)
        #expect(total.doneLeafCount == 1)
        #expect(total.estimatedMinutesSum == 135)
        #expect(total.actualMinutesSum == 65)
        #expect(total.weightedProgressWeightSum == 5.0)
        #expect(total.weightedProgressNumerator == 360.0)
        #expect(total.weightedProgress == 72)

        let byOwner = Dictionary(uniqueKeysWithValues: ownerGroups.map { ($0.groupLabel, $0) })
        #expect(byOwner["alice"]?.weightedProgress == 20)
        #expect(byOwner["bob"]?.weightedProgress == 80)
        #expect(byOwner["(none)"]?.weightedProgress == 100)
        #expect(byOwner["carol"]?.activeLeafCount == 0)
        #expect(byOwner["carol"]?.weightedProgress == 0)

        let (typeGroups, typeTotal) = try aggregator.queryRollup(filter: .all, groupBy: .type)
        let byType = Dictionary(uniqueKeysWithValues: typeGroups.map { ($0.groupLabel, $0) })
        #expect(byType["feature"]?.weightedProgress == 20)
        #expect(byType["bug"]?.weightedProgress == 80)
        #expect(byType["task"]?.weightedProgress == 100)
        #expect(byType["epic"]?.activeLeafCount == 0)
        #expect(typeTotal.weightedProgress == 72)

        let (msGroups, _) = try aggregator.queryRollup(filter: .all, groupBy: .milestone)
        let byMs = Dictionary(uniqueKeysWithValues: msGroups.map { ($0.groupLabel, $0) })
        #expect(byMs["M1"]?.weightedProgress == 65) // (1*20 + 3*80) / 4 = 260/4 = 65
        #expect(byMs["M2"]?.activeLeafCount == 0)
        #expect(byMs["(none)"]?.weightedProgress == 100)

        let (_, canceledOnly) = try aggregator.queryRollup(
            filter: TaskFilter(statuses: [.canceled]),
            groupBy: .none
        )
        #expect(canceledOnly.activeLeafCount == 0)
        #expect(canceledOnly.weightedProgressWeightSum == 0)
        #expect(canceledOnly.weightedProgress == 0)
    }
}
