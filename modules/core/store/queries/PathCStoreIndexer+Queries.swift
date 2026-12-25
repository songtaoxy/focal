import Foundation
import SQLite3

extension PathCStoreIndexer {
    private static let sqlSelectAllProjects = """
        SELECT project_path, parent_path, depth, slug, title, order_key, has_meta_file, meta_mtime, status, icon,
               project_id, parent_project_id, mount_id, record_kind
        FROM projects
        WHERE project_path NOT LIKE '%.md'
        ORDER BY depth ASC, order_key ASC, title ASC;
        """

    private static let sqlSelectProjectTaskCounts = """
        SELECT project_path, COUNT(*)
        FROM tasks
        WHERE is_archived = 0 AND record_kind = 'task' AND (? = 1 OR is_private = 0)
        GROUP BY project_path;
        """

    private static let sqlFetchBodyMarkdown = """
        SELECT file_path, body_markdown
        FROM tasks
        WHERE anchor_id = ?
        LIMIT 1;
        """

    private static let sqlSelectNegativeCache = """
        SELECT absolute_path, file_mtime, file_size
        FROM ignored_files_cache
        WHERE (? IS NULL OR mount_id = ?);
        """

    private static let sqlSelectClipColumns = """
        t.anchor_id, t.file_path, t.project_path, t.parent_anchor_id, t.section, t.order_key,
        t.status, t.title, t.priority, t.tags_text, t.is_private, t.due, t.scheduled, t.done,
        t.remind, t.est_minutes, t.act_minutes, t.recurrence, t.custom_cols_json, t.body_markdown,
        t.archived_from, t.project_id, t.parent_project_id, t.mount_id
        """

    static func fetchProjectsWithCounts(
        stmtCache: PreparedStmtCache,
        includePrivate: Bool
    ) throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        let projects = try stmtCache.withStatement(sqlSelectAllProjects) { stmt, _ in
            var result: [ProjectNode] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let path = SQLiteConnection.columnString(stmt, at: 0)
                guard !path.isEmpty else { continue }
                let parent = SQLiteConnection.columnOptionalString(stmt, at: 1)
                let depth = Int(sqlite3_column_int64(stmt, 2))
                let slug = SQLiteConnection.columnString(stmt, at: 3)
                let title = SQLiteConnection.columnString(stmt, at: 4)
                let orderKey = SQLiteConnection.columnString(stmt, at: 5)
                let hasMeta = sqlite3_column_int64(stmt, 6) != 0
                let metaMtime = sqlite3_column_double(stmt, 7)
                let status = SQLiteConnection.columnString(stmt, at: 8)
                let icon = SQLiteConnection.columnOptionalString(stmt, at: 9)
                let projectID = SQLiteConnection.columnOptionalString(stmt, at: 10)
                let parentProjectID = SQLiteConnection.columnOptionalString(stmt, at: 11)
                let mountID = SQLiteConnection.columnOptionalString(stmt, at: 12)
                let kindRaw = SQLiteConnection.columnString(stmt, at: 13)
                result.append(ProjectNode(
                    projectPath: path,
                    parentPath: parent,
                    depth: depth,
                    slug: slug.isEmpty ? nil : slug,
                    title: title.isEmpty ? nil : title,
                    status: status.isEmpty ? "active" : status,
                    orderKey: orderKey.isEmpty ? "a0" : orderKey,
                    icon: icon,
                    hasMetaFile: hasMeta,
                    metaMtime: metaMtime,
                    projectID: projectID,
                    parentProjectID: parentProjectID,
                    mountID: mountID,
                    recordKind: FocalRecordKind(rawValue: kindRaw) ?? .task
                ))
            }
            return result
        }
        let counts = try stmtCache.withStatement(sqlSelectProjectTaskCounts) { stmt, db in
            try SQLiteConnection.bind(.int(includePrivate ? 1 : 0), at: 1, to: stmt, db: db)
            var map: [String: Int] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let path = SQLiteConnection.columnString(stmt, at: 0)
                let count = Int(sqlite3_column_int64(stmt, 1))
                if !path.isEmpty { map[path] = count }
            }
            return map
        }
        return (projects, counts)
    }

    static func fetchTaskBodyMarkdown(
        stmtCache: PreparedStmtCache,
        anchorID: AnchorID
    ) throws -> String? {
        try stmtCache.withStatement(sqlFetchBodyMarkdown) { stmt, db in
            try SQLiteConnection.bind(.text(anchorID.rawValue), at: 1, to: stmt, db: db)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let filePath = SQLiteConnection.columnString(stmt, at: 0)
            guard !filePath.isEmpty else { return nil }
            return SQLiteConnection.columnString(stmt, at: 1)
        }
    }

    static func fetchNegativeCache(
        stmtCache: PreparedStmtCache,
        mountID: String? = nil
    ) throws -> NegativeMtimeCache {
        let mountBind: SQLiteBindValue = mountID.map { .text($0) } ?? .null
        return try stmtCache.withStatement(sqlSelectNegativeCache) { stmt, db in
            try stmtCache.bindAll([mountBind, mountBind], to: stmt, db: db)
            var entries: [String: NegativeMtimeCache.Entry] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let path = SQLiteConnection.columnString(stmt, at: 0)
                guard !path.isEmpty else { continue }
                entries[path] = NegativeMtimeCache.Entry(
                    mtime: sqlite3_column_double(stmt, 1),
                    size: sqlite3_column_int64(stmt, 2)
                )
            }
            return NegativeMtimeCache(entries: entries)
        }
    }

    static func fetchClipRecords(
        stmtCache: PreparedStmtCache,
        mountID: String? = nil,
        projectID: String? = nil,
        includePrivate: Bool = true,
        searchQuery: String? = nil,
        limit: Int = 200
    ) throws -> [TaskFileDocument] {
        guard limit > 0 else { return [] }
        var conditions: [String] = ["t.record_kind = 'clip'"]
        var bindings: [SQLiteBindValue] = []
        if !includePrivate { conditions.append("t.is_private = 0") }
        if let mountID, !mountID.isEmpty {
            conditions.append("t.mount_id = ?")
            bindings.append(.text(mountID))
        }
        if let projectID, !projectID.isEmpty {
            conditions.append("t.project_id = ?")
            bindings.append(.text(projectID))
        }
        if let searchQuery, !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let fts = FTS5TokenizerBridge.buildFTS5Query(searchQuery)
            guard !fts.isEmpty else { return [] }
            conditions.append("t.anchor_id IN (SELECT anchor_id FROM task_fts WHERE task_fts MATCH ?)")
            bindings.append(.text(fts))
        }
        bindings.append(.int(Int64(limit)))
        let sql = """
            SELECT \(sqlSelectClipColumns)
            FROM tasks t
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY t.file_mtime DESC, t.order_key ASC, t.title ASC
            LIMIT ?;
            """
        let decoder = JSONDecoder()
        return try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll(bindings, to: stmt, db: db)
            var docs: [TaskFileDocument] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let anchorID = AnchorID(rawValue: SQLiteConnection.columnString(stmt, at: 0)) else { continue }
                let tagsText = SQLiteConnection.columnString(stmt, at: 9)
                let customJSON = SQLiteConnection.columnString(stmt, at: 18)
                let custom: [String: String] = {
                    guard !customJSON.isEmpty, let data = customJSON.data(using: .utf8),
                          let decoded = try? decoder.decode([String: String].self, from: data) else { return [:] }
                    return decoded
                }()
                let meta = InlineMeta(
                    priority: SQLiteConnection.columnOptionalString(stmt, at: 8).flatMap(Priority.init(rawValue:)),
                    tags: tagsText.isEmpty ? [] : tagsText.split(separator: " ").map(String.init),
                    isPrivate: sqlite3_column_int64(stmt, 10) != 0,
                    due: SQLiteConnection.columnOptionalString(stmt, at: 11),
                    scheduled: SQLiteConnection.columnOptionalString(stmt, at: 12),
                    done: SQLiteConnection.columnOptionalString(stmt, at: 13),
                    remind: SQLiteConnection.columnOptionalString(stmt, at: 14),
                    estimatedMinutes: SQLiteConnection.columnOptionalInt(stmt, at: 15),
                    actualMinutes: SQLiteConnection.columnOptionalInt(stmt, at: 16),
                    recurrence: SQLiteConnection.columnOptionalString(stmt, at: 17),
                    customColumns: custom
                )
                docs.append(TaskFileDocument(
                    anchorID: anchorID,
                    filePath: SQLiteConnection.columnString(stmt, at: 1),
                    projectPath: SQLiteConnection.columnString(stmt, at: 2),
                    parentAnchorID: SQLiteConnection.columnOptionalString(stmt, at: 3).flatMap(AnchorID.init(rawValue:)),
                    section: SQLiteConnection.columnString(stmt, at: 4),
                    orderKey: SQLiteConnection.columnString(stmt, at: 5),
                    status: TaskStatus(rawValue: SQLiteConnection.columnString(stmt, at: 6)) ?? .todo,
                    title: SQLiteConnection.columnString(stmt, at: 7),
                    meta: meta,
                    bodyMarkdown: SQLiteConnection.columnString(stmt, at: 19),
                    archivedFrom: SQLiteConnection.columnOptionalString(stmt, at: 20),
                    projectID: SQLiteConnection.columnOptionalString(stmt, at: 21),
                    parentProjectID: SQLiteConnection.columnOptionalString(stmt, at: 22),
                    mountID: SQLiteConnection.columnOptionalString(stmt, at: 23),
                    recordKind: .clip
                ))
            }
            return docs
        }
    }
}
