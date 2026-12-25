import Foundation
import SQLite3

/// Native SQLite analytics query reusing `LeafRollupQuery` for leaf-only effort deduplication.
final class WorkspaceAnalyticsQuery {
    private let stmtCache: PreparedStmtCache
    private let rollupQuery: LeafRollupQuery

    init(stmtCache: PreparedStmtCache, rollupQuery: LeafRollupQuery) {
        self.stmtCache = stmtCache
        self.rollupQuery = rollupQuery
    }

    func execute(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) throws -> WorkspaceAnalyticsReport {
        let refDate = Self.resolveReferenceDate(referenceDate)
        let privacySQL = includePrivate ? "" : " AND t.is_private = 0"
        let filter = TaskFilter(includePrivate: includePrivate)

        let (statusGroups, total) = try rollupQuery.execute(filter: filter, groupBy: .status)
        var statusCounts: [TaskStatus: Int] = Dictionary(uniqueKeysWithValues: TaskStatus.allCases.map { ($0, 0) })
        for group in statusGroups {
            if let status = TaskStatus(rawValue: group.groupLabel) {
                statusCounts[status] = group.totalCount
            }
        }

        let (priorityGroups, _) = try rollupQuery.execute(filter: filter, groupBy: .priority)
        let priorityCounts = Self.buildPriorityBuckets(from: priorityGroups)
        let scannedFileCount = try queryScannedFileCount()
        let (overdueCount, dueTodayCount) = try queryDueCounts(refDate: refDate, privacySQL: privacySQL)
        let trend30Days = try queryTrend30Days(refDate: refDate, privacySQL: privacySQL)
        let trend7Days = Array(trend30Days.suffix(7))

        let doneTodayTasks = try queryTaskSummaries(
            whereSuffix: "t.status = 'done' AND t.done IS NOT NULL AND length(t.done) >= 10 AND substr(t.done, 1, 10) = ?\(privacySQL)",
            bindings: [.text(refDate)]
        )
        let canceledTodayTasks = try queryTaskSummaries(
            whereSuffix: "t.status = 'canceled' AND t.done IS NOT NULL AND length(t.done) >= 10 AND substr(t.done, 1, 10) = ?\(privacySQL)",
            bindings: [.text(refDate)]
        )
        let doingTasks = try queryTaskSummaries(
            whereSuffix: "t.status = 'doing'\(privacySQL)",
            bindings: []
        )
        let blockedTasks = try queryTaskSummaries(
            whereSuffix: "t.status = 'blocked'\(privacySQL)",
            bindings: []
        )
        let dueOrOverdueTasks = try queryTaskSummaries(
            whereSuffix: "t.status IN ('todo', 'doing', 'blocked') AND t.due IS NOT NULL AND length(t.due) >= 10 AND substr(t.due, 1, 10) <= ?\(privacySQL)",
            bindings: [.text(refDate)]
        )
        let doneTodayLeafActual = doneTodayTasks.reduce(0) { $0 + ($1.isLeaf ? $1.actualMinutes : 0) }

        return WorkspaceAnalyticsReport(
            referenceDate: refDate,
            includePrivate: includePrivate,
            scannedFileCount: scannedFileCount,
            totalCount: total.totalCount,
            leafCount: total.leafCount,
            doneLeafCount: total.doneLeafCount,
            statusCounts: statusCounts,
            priorityCounts: priorityCounts,
            overdueCount: overdueCount,
            dueTodayCount: dueTodayCount,
            estimatedLeafMinutes: total.estimatedMinutesSum,
            actualLeafMinutes: total.actualMinutesSum,
            doneTodayCount: doneTodayTasks.count,
            canceledTodayCount: canceledTodayTasks.count,
            doneTodayLeafActualMinutes: doneTodayLeafActual,
            trend7Days: trend7Days,
            trend30Days: trend30Days,
            doneTodayTasks: doneTodayTasks,
            doingTasks: doingTasks,
            blockedTasks: blockedTasks,
            dueOrOverdueTasks: dueOrOverdueTasks,
            canceledTodayTasks: canceledTodayTasks
        )
    }

    private func queryScannedFileCount() throws -> Int {
        try stmtCache.withStatement("SELECT COUNT(*) FROM projects WHERE record_kind = 'task';") { stmt, db in
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_ROW else {
                throw SQLiteError.executionFailed(
                    context: "analytics project count",
                    code: rc,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    private func queryDueCounts(refDate: String, privacySQL: String) throws -> (overdue: Int, dueToday: Int) {
        let sql = """
            SELECT
                COALESCE(SUM(CASE WHEN substr(t.due, 1, 10) < ? THEN 1 ELSE 0 END), 0),
                COALESCE(SUM(CASE WHEN substr(t.due, 1, 10) = ? THEN 1 ELSE 0 END), 0)
            FROM tasks t
            WHERE t.record_kind = 'task'
              AND t.status IN ('todo', 'doing', 'blocked')
              AND t.due IS NOT NULL
              AND length(t.due) >= 10\(privacySQL);
            """
        return try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll([.text(refDate), .text(refDate)], to: stmt, db: db)
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_ROW else {
                throw SQLiteError.executionFailed(
                    context: "analytics due counts",
                    code: rc,
                    message: String(cString: sqlite3_errmsg(db))
                )
            }
            return (Int(sqlite3_column_int64(stmt, 0)), Int(sqlite3_column_int64(stmt, 1)))
        }
    }

    private func queryTrend30Days(refDate: String, privacySQL: String) throws -> [DailyCompletionPoint] {
        let dates = Self.trailingDates(endingAt: refDate, count: 30)
        guard let startDate = dates.first, let endDate = dates.last else { return [] }
        let sql = """
            SELECT substr(t.done, 1, 10) AS day_key, COUNT(*), COALESCE(SUM(t.leaf_act), 0)
            FROM tasks t
            WHERE t.record_kind = 'task'
              AND t.status = 'done'
              AND t.done IS NOT NULL
              AND length(t.done) >= 10
              AND substr(t.done, 1, 10) BETWEEN ? AND ?\(privacySQL)
            GROUP BY day_key
            ORDER BY day_key ASC;
            """
        let buckets = try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll([.text(startDate), .text(endDate)], to: stmt, db: db)
            var map: [String: (count: Int, act: Int)] = [:]
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else {
                    throw SQLiteError.executionFailed(
                        context: "analytics trend query",
                        code: rc,
                        message: String(cString: sqlite3_errmsg(db))
                    )
                }
                let day = SQLiteConnection.columnString(stmt, at: 0)
                map[day] = (Int(sqlite3_column_int64(stmt, 1)), Int(sqlite3_column_int64(stmt, 2)))
            }
            return map
        }
        return dates.map { day in
            let hit = buckets[day]
            return DailyCompletionPoint(date: day, completedCount: hit?.count ?? 0, actualLeafMinutes: hit?.act ?? 0)
        }
    }

    private func queryTaskSummaries(whereSuffix: String, bindings: [SQLiteBindValue]) throws -> [AnalyticsTaskSummary] {
        let sql = """
            SELECT t.anchor_id, t.title, t.priority, t.is_private, t.is_leaf,
                   COALESCE(t.act_minutes, 0), COALESCE(t.est_minutes, 0), t.due,
                   t.project_path, t.line_number
            FROM tasks t
            WHERE t.record_kind = 'task' AND \(whereSuffix)
            ORDER BY t.project_path ASC, t.line_number ASC;
            """
        return try stmtCache.withStatement(sql) { stmt, db in
            try stmtCache.bindAll(bindings, to: stmt, db: db)
            var rows: [AnalyticsTaskSummary] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else {
                    throw SQLiteError.executionFailed(
                        context: "analytics task summaries",
                        code: rc,
                        message: String(cString: sqlite3_errmsg(db))
                    )
                }
                guard let anchorID = AnchorID(rawValue: SQLiteConnection.columnString(stmt, at: 0)) else { continue }
                rows.append(AnalyticsTaskSummary(
                    anchorID: anchorID,
                    title: SQLiteConnection.columnString(stmt, at: 1),
                    priority: SQLiteConnection.columnOptionalString(stmt, at: 2).flatMap { Priority(rawValue: $0) },
                    isPrivate: sqlite3_column_int64(stmt, 3) != 0,
                    isLeaf: sqlite3_column_int64(stmt, 4) != 0,
                    actualMinutes: Int(sqlite3_column_int64(stmt, 5)),
                    estimatedMinutes: Int(sqlite3_column_int64(stmt, 6)),
                    due: SQLiteConnection.columnOptionalString(stmt, at: 7),
                    projectPath: SQLiteConnection.columnString(stmt, at: 8),
                    lineNumber: Int(sqlite3_column_int64(stmt, 9))
                ))
            }
            return rows
        }
    }

    private static func buildPriorityBuckets(from groups: [TaskGroupRollup]) -> [PriorityDistributionBucket] {
        let lookup = Dictionary(uniqueKeysWithValues: groups.map { ($0.groupLabel, $0) })
        let ordered: [(Priority?, String)] = [
            (.p0, "p0"), (.p1, "p1"), (.p2, "p2"), (.p3, "p3"), (nil, "(none)")
        ]
        return ordered.map { priority, label in
            let row = lookup[label]
            return PriorityDistributionBucket(
                priority: priority,
                label: label,
                totalCount: row?.totalCount ?? 0,
                leafCount: row?.leafCount ?? 0,
                doneLeafCount: row?.doneLeafCount ?? 0
            )
        }
    }

    static func resolveReferenceDate(_ raw: String?) -> String {
        if let raw, parseISODate(raw) != nil {
            return String(raw.prefix(10))
        }
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    private static func parseISODate(_ raw: String) -> Date? {
        let prefix = String(raw.prefix(10))
        let parts = prefix.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = DateComponents(year: year, month: month, day: day)
        return cal.date(from: comps)
    }

    private static func trailingDates(endingAt refDate: String, count: Int) -> [String] {
        guard count > 0, let end = parseISODate(refDate) else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return (0..<count).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: end) else { return nil }
            let comps = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
        }
    }
}
