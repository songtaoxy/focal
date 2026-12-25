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
                result.append(readRollupRow(stmt: stmt, groupBy: groupBy))
            }
            return result
        }

        let total = combineTotalRollup(groups: groups)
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
        let aggCols = Self.aggregateColumnsSQL

        if let managementSQL = managementGroupSQL(groupBy: groupBy, aggCols: aggCols, whereSQL: whereSQL) {
            return managementSQL
        }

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
        case .owner, .type, .milestone:
            return ("SELECT 'all', \(aggCols) FROM tasks t \(whereSQL);", [])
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
