import Foundation
import SQLite3

/// Leaf-only SQLite Rollup query engine preventing parent-child double counting of est/act.
/// Executes directly over WAL + mmap covering indexes via `PreparedStmtCache`.
final class LeafRollupQuery {
    private let stmtCache: PreparedStmtCache

    struct SQLFilterClause {
        let whereSQL: String
        let bindings: [SQLiteBindValue]
        let matchesNothing: Bool
    }

    init(stmtCache: PreparedStmtCache) {
        self.stmtCache = stmtCache
    }

    func execute(
        filter: TaskFilter,
        groupBy: TaskGroupKey
    ) throws -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        let clause = buildFilterClause(filter)
        if clause.matchesNothing {
            let empty = TaskGroupRollup(
                groupLabel: "all",
                totalCount: 0,
                leafCount: 0,
                doneLeafCount: 0,
                estimatedMinutesSum: 0,
                actualMinutesSum: 0
            )
            return ([], empty)
        }

        let (sql, extraBindings) = buildRollupSQL(groupBy: groupBy, whereSQL: clause.whereSQL)
        let allBindings = extraBindings + clause.bindings

        let groups = try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll(allBindings, to: stmt, db: db)
            var result: [TaskGroupRollup] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else {
                    throw SQLiteError.executionFailed(
                        context: "leaf rollup query",
                        code: rc,
                        message: String(cString: sqlite3_errmsg(db))
                    )
                }
                let rawLabel = SQLiteConnection.columnString(stmt, at: 0)
                let label: String
                if groupBy == .priority {
                    switch rawLabel {
                    case "0": label = "p0"
                    case "1": label = "p1"
                    case "2": label = "p2"
                    case "3": label = "p3"
                    default: label = "(none)"
                    }
                } else {
                    label = rawLabel
                }
                result.append(TaskGroupRollup(
                    groupLabel: label,
                    totalCount: Int(sqlite3_column_int64(stmt, 1)),
                    leafCount: Int(sqlite3_column_int64(stmt, 2)),
                    doneLeafCount: Int(sqlite3_column_int64(stmt, 3)),
                    estimatedMinutesSum: Int(sqlite3_column_int64(stmt, 4)),
                    actualMinutesSum: Int(sqlite3_column_int64(stmt, 5))
                ))
            }
            return result
        }

        var totalCount = 0
        var leafCount = 0
        var doneLeafCount = 0
        var estSum = 0
        var actSum = 0
        for g in groups {
            totalCount += g.totalCount
            leafCount += g.leafCount
            doneLeafCount += g.doneLeafCount
            estSum += g.estimatedMinutesSum
            actSum += g.actualMinutesSum
        }

        let total = TaskGroupRollup(
            groupLabel: "all",
            totalCount: totalCount,
            leafCount: leafCount,
            doneLeafCount: doneLeafCount,
            estimatedMinutesSum: estSum,
            actualMinutesSum: actSum
        )
        return (groupBy == .none ? [] : groups, total)
    }

    func buildFilterClause(_ filter: TaskFilter) -> SQLFilterClause {
        var conditions: [String] = ["t.record_kind = 'task'"]
        var bindings: [SQLiteBindValue] = []

        if !filter.includePrivate {
            conditions.append("t.is_private = 0")
        }

        if let statuses = filter.statuses {
            if statuses.isEmpty {
                return SQLFilterClause(whereSQL: "WHERE 1 = 0", bindings: [], matchesNothing: true)
            }
            let sorted = statuses.map(\.rawValue).sorted()
            let placeholders = Array(repeating: "?", count: sorted.count).joined(separator: ", ")
            conditions.append("t.status IN (\(placeholders))")
            bindings.append(contentsOf: sorted.map { .text($0) })
        }

        if let priorities = filter.priorities {
            if priorities.isEmpty {
                return SQLFilterClause(whereSQL: "WHERE 1 = 0", bindings: [], matchesNothing: true)
            }
            let sorted = priorities.map(\.rawValue).sorted()
            let placeholders = Array(repeating: "?", count: sorted.count).joined(separator: ", ")
            conditions.append("t.priority IN (\(placeholders))")
            bindings.append(contentsOf: sorted.map { .text($0) })
        }

        if let tags = filter.tags {
            if tags.isEmpty {
                return SQLFilterClause(whereSQL: "WHERE 1 = 0", bindings: [], matchesNothing: true)
            }
            let sorted = tags.sorted()
            let placeholders = Array(repeating: "?", count: sorted.count).joined(separator: ", ")
            conditions.append(
                "EXISTS (SELECT 1 FROM task_meta tm WHERE tm.anchor_id = t.anchor_id AND tm.meta_kind = 'tag' AND tm.meta_value IN (\(placeholders)))"
            )
            bindings.append(contentsOf: sorted.map { .text($0) })
        }

        if let prefix = filter.projectPathPrefix {
            let normalized = ProjectNode.normalizePath(prefix)
            if !normalized.isEmpty {
                if normalized.lowercased().hasSuffix(".md") {
                    conditions.append("INSTR(t.project_path, ?) = 1")
                    bindings.append(.text(normalized))
                } else {
                    conditions.append("(t.project_path = ? OR INSTR(t.project_path, ?) = 1)")
                    bindings.append(.text(normalized))
                    bindings.append(.text(normalized + "/"))
                }
            }
        }

        if let rawQuery = filter.searchQuery {
            let ftsQuery = FTS5TokenizerBridge.buildFTS5Query(rawQuery)
            if ftsQuery.isEmpty {
                if !rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return SQLFilterClause(whereSQL: "WHERE 1 = 0", bindings: [], matchesNothing: true)
                }
            } else {
                conditions.append(
                    "t.anchor_id IN (SELECT anchor_id FROM task_fts WHERE task_fts MATCH ?)"
                )
                bindings.append(.text(ftsQuery))
            }
        }

        let whereSQL = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        return SQLFilterClause(whereSQL: whereSQL, bindings: bindings, matchesNothing: false)
    }

    private func buildRollupSQL(
        groupBy: TaskGroupKey,
        whereSQL: String
    ) -> (sql: String, extraBindings: [SQLiteBindValue]) {
        let aggCols = """
            COUNT(*),
            COALESCE(SUM(t.is_leaf), 0),
            COALESCE(SUM(t.leaf_done), 0),
            COALESCE(SUM(t.leaf_est), 0),
            COALESCE(SUM(t.leaf_act), 0)
            """

        switch groupBy {
        case .none:
            return ("SELECT 'all', \(aggCols) FROM tasks t \(whereSQL);", [])
        case .status:
            return (
                "SELECT t.status, \(aggCols) FROM tasks t \(whereSQL) GROUP BY t.status ORDER BY t.status;",
                []
            )
        case .priority:
            return (
                "SELECT t.priority_rank, \(aggCols) FROM tasks t \(whereSQL) GROUP BY t.priority_rank ORDER BY t.priority_rank;",
                []
            )
        case .project:
            return (
                "SELECT t.project_path, \(aggCols) FROM tasks t \(whereSQL) GROUP BY t.project_path ORDER BY t.project_path;",
                []
            )
        case .section:
            return (
                "SELECT t.section, \(aggCols) FROM tasks t \(whereSQL) GROUP BY t.section ORDER BY t.section;",
                []
            )
        case let .customColumn(columnKey):
            return (
                """
                SELECT COALESCE(m.meta_value, '(none)'), \(aggCols)
                FROM tasks t
                LEFT JOIN task_meta m
                    ON m.anchor_id = t.anchor_id
                    AND m.meta_kind = 'col'
                    AND m.meta_key = ?
                \(whereSQL)
                GROUP BY COALESCE(m.meta_value, '(none)')
                ORDER BY COALESCE(m.meta_value, '(none)');
                """,
                [.text(columnKey)]
            )
        }
    }
}
