import Foundation
import SQLite3

/// Multi-dimensional SmartGrid query orchestrator producing immutable `TaskGridSnapshot`s.
final class SmartGridAggregator {
    private let connection: SQLiteConnection
    private let stmtCache: PreparedStmtCache
    private let rollupQuery: LeafRollupQuery
    private let analyticsQuery: WorkspaceAnalyticsQuery
    private let decoder = JSONDecoder()

    private static let taskColumns = """
        t.anchor_id, t.project_path, t.section, t.line_number, t.indent_level,
        t.parent_anchor_id, t.status, t.title, t.notes_json, t.priority,
        t.tags_text, t.is_private, t.due, t.scheduled, t.done, t.remind,
        t.est_minutes, t.act_minutes, t.recurrence, t.custom_cols_json, t.raw_line,
        t.management_json
        """

    private static let sqlFetchByAnchor =
        "SELECT \(taskColumns) FROM tasks t WHERE t.anchor_id = ? LIMIT 1;"

    private static let sqlSearchFTS = """
        SELECT \(taskColumns)
        FROM task_fts f
        INNER JOIN tasks t ON t.anchor_id = f.anchor_id
        WHERE task_fts MATCH ?
        ORDER BY bm25(task_fts) ASC, t.project_path ASC, t.line_number ASC
        LIMIT ?;
        """

    init(connection: SQLiteConnection, stmtCache: PreparedStmtCache) {
        self.connection = connection
        self.stmtCache = stmtCache
        let rollup = LeafRollupQuery(stmtCache: stmtCache)
        self.rollupQuery = rollup
        self.analyticsQuery = WorkspaceAnalyticsQuery(stmtCache: stmtCache, rollupQuery: rollup)
    }

    func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) throws -> WorkspaceAnalyticsReport {
        try analyticsQuery.execute(includePrivate: includePrivate, referenceDate: referenceDate)
    }

    func queryRollup(
        filter: TaskFilter,
        groupBy: TaskGroupKey
    ) throws -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        try rollupQuery.execute(filter: filter, groupBy: groupBy)
    }

    func queryGrid(
        filter: TaskFilter,
        groupBy: TaskGroupKey,
        sortBy: TaskSortKey
    ) throws -> TaskGridSnapshot {
        let rollupResult = try rollupQuery.execute(filter: filter, groupBy: groupBy)
        let clause = rollupQuery.buildFilterClause(filter)
        if clause.matchesNothing {
            return TaskGridSnapshot(tasks: [], groups: rollupResult.groups, totalRollup: rollupResult.total)
        }

        let orderSQL = orderByClause(for: sortBy)
        let sql = "SELECT \(Self.taskColumns) FROM tasks t \(clause.whereSQL) \(orderSQL);"

        let tasks = try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll(clause.bindings, to: stmt, db: db)
            return try collectTaskNodes(stmt: stmt, db: db, context: "queryGrid")
        }

        return TaskGridSnapshot(
            tasks: tasks,
            groups: rollupResult.groups,
            totalRollup: rollupResult.total
        )
    }

    func searchFTS(query: String, limit: Int) throws -> [TaskNode] {
        guard limit > 0 else { return [] }
        let ftsQuery = FTS5TokenizerBridge.buildFTS5Query(query)
        guard !ftsQuery.isEmpty else { return [] }

        return try stmtCache.withStatement(Self.sqlSearchFTS) { stmt, db in
            try stmtCache.bindAll([.text(ftsQuery), .int(Int64(limit))], to: stmt, db: db)
            return try collectTaskNodes(stmt: stmt, db: db, context: "searchFTS")
        }
    }

    func fetchTask(anchorID: AnchorID) throws -> TaskNode? {
        try stmtCache.withStatement(Self.sqlFetchByAnchor) { stmt, db in
            try SQLiteConnection.bind(.text(anchorID.rawValue), at: 1, to: stmt, db: db)
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return nil }
            guard rc == SQLITE_ROW else {
                throw SQLiteError.executionFailed(
                    context: "fetchTask \(anchorID.rawValue)",
                    code: rc,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
            return readTaskNode(from: stmt)
        }
    }

    private func collectTaskNodes(
        stmt: OpaquePointer,
        db: OpaquePointer,
        context: String
    ) throws -> [TaskNode] {
        var nodes: [TaskNode] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw SQLiteError.executionFailed(
                    context: context,
                    code: rc,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
            if let node = readTaskNode(from: stmt) {
                nodes.append(node)
            }
        }
        return nodes
    }

    private func readTaskNode(from stmt: OpaquePointer) -> TaskNode? {
        let anchorRaw = SQLiteConnection.columnString(stmt, at: 0)
        guard let anchorID = AnchorID(rawValue: anchorRaw) else { return nil }

        let projectPath = SQLiteConnection.columnString(stmt, at: 1)
        let section = SQLiteConnection.columnString(stmt, at: 2)
        let lineNumber = Int(sqlite3_column_int64(stmt, 3))
        let indentLevel = Int(sqlite3_column_int64(stmt, 4))
        let parentAnchorID = SQLiteConnection.columnOptionalString(stmt, at: 5).flatMap { AnchorID(rawValue: $0) }
        let statusRaw = SQLiteConnection.columnString(stmt, at: 6)
        let status = TaskStatus(rawValue: statusRaw) ?? .todo
        let title = SQLiteConnection.columnString(stmt, at: 7)
        let notesJSON = SQLiteConnection.columnString(stmt, at: 8)
        let priority = SQLiteConnection.columnOptionalString(stmt, at: 9).flatMap { Priority(rawValue: $0) }
        let tagsText = SQLiteConnection.columnString(stmt, at: 10)
        let isPrivate = sqlite3_column_int64(stmt, 11) != 0
        let due = SQLiteConnection.columnOptionalString(stmt, at: 12)
        let scheduled = SQLiteConnection.columnOptionalString(stmt, at: 13)
        let done = SQLiteConnection.columnOptionalString(stmt, at: 14)
        let remind = SQLiteConnection.columnOptionalString(stmt, at: 15)
        let estMinutes = SQLiteConnection.columnOptionalInt(stmt, at: 16)
        let actMinutes = SQLiteConnection.columnOptionalInt(stmt, at: 17)
        let recurrence = SQLiteConnection.columnOptionalString(stmt, at: 18)
        let colsJSON = SQLiteConnection.columnString(stmt, at: 19)
        let rawLine = SQLiteConnection.columnString(stmt, at: 20)
        let mgmtJSON = SQLiteConnection.columnString(stmt, at: 21)

        let notes = decodeStringArray(notesJSON)
        let tags = tagsText.isEmpty ? [] : tagsText.split(separator: " ").map(String.init)
        let customCols = decodeDictionary(colsJSON)
        let management = decodeManagement(mgmtJSON)

        let meta = InlineMeta(
            priority: priority,
            tags: tags,
            isPrivate: isPrivate,
            due: due,
            scheduled: scheduled,
            done: done,
            remind: remind,
            estimatedMinutes: estMinutes,
            actualMinutes: actMinutes,
            recurrence: recurrence,
            customColumns: customCols,
            management: management
        )

        return TaskNode(
            anchorID: anchorID,
            projectPath: projectPath,
            section: section,
            lineNumber: lineNumber,
            indentLevel: indentLevel,
            parentAnchorID: parentAnchorID,
            status: status,
            title: title,
            notes: notes,
            meta: meta,
            rawLine: rawLine
        )
    }

    private func orderByClause(for sortBy: TaskSortKey) -> String {
        switch sortBy {
        case .lineOrder:
            return "ORDER BY t.project_path ASC, t.line_number ASC"
        case .priority:
            return "ORDER BY t.priority_rank ASC, COALESCE(t.due, '9999-99-99') ASC, t.project_path ASC, t.line_number ASC"
        case .due:
            return "ORDER BY CASE WHEN t.due IS NULL THEN 1 ELSE 0 END ASC, t.due ASC, t.priority_rank ASC, t.line_number ASC"
        case .status:
            return "ORDER BY t.status ASC, t.priority_rank ASC, t.project_path ASC, t.line_number ASC"
        case .title:
            return "ORDER BY t.title COLLATE NOCASE ASC, t.project_path ASC, t.line_number ASC"
        }
    }

    private func decodeStringArray(_ json: String) -> [String] {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let result = try? decoder.decode([String].self, from: data) else {
            return []
        }
        return result
    }

    private func decodeDictionary(_ json: String) -> [String: String] {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let result = try? decoder.decode([String: String].self, from: data) else {
            return [:]
        }
        return result
    }

    private func decodeManagement(_ json: String) -> TaskManagementMeta? {
        guard !json.isEmpty, let data = json.data(using: .utf8),
              let result = try? decoder.decode(TaskManagementMeta.self, from: data),
              !result.isEmpty else {
            return nil
        }
        return result
    }
}
