import Foundation
import SQLite3

extension LeafRollupQuery {
    /// SQL fragment computing effective leaf progress (`x-focal-rollup.leafProgressRule`).
    static let leafProgressSQL = """
        CASE
            WHEN t.status = 'done' THEN 100.0
            WHEN t.progress IS NULL THEN 0.0
            WHEN t.progress < 0 THEN 0.0
            WHEN t.progress > 100 THEN 100.0
            ELSE CAST(t.progress AS REAL)
        END
        """

    /// SQL fragment computing effective leaf weight (`x-focal-rollup.leafWeightRule`).
    static let leafWeightSQL = """
        CASE
            WHEN t.weight IS NOT NULL AND t.weight > 0 THEN t.weight
            ELSE 1.0
        END
        """

    /// Shared aggregate columns for standard + active-leaf weighted progress Rollup.
    static let aggregateColumnsSQL = """
        COUNT(*),
        COALESCE(SUM(t.is_leaf), 0),
        COALESCE(SUM(t.leaf_done), 0),
        COALESCE(SUM(t.leaf_est), 0),
        COALESCE(SUM(t.leaf_act), 0),
        COALESCE(SUM(CASE WHEN t.is_leaf = 1 AND t.status != 'canceled' THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN t.is_leaf = 1 AND t.status != 'canceled' THEN (\(leafWeightSQL)) * (\(leafProgressSQL)) ELSE 0.0 END), 0.0),
        COALESCE(SUM(CASE WHEN t.is_leaf = 1 AND t.status != 'canceled' THEN (\(leafWeightSQL)) ELSE 0.0 END), 0.0)
        """

    func readRollupRow(stmt: OpaquePointer, groupBy: TaskGroupKey) -> TaskGroupRollup {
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
        return TaskGroupRollup(
            groupLabel: label,
            totalCount: Int(sqlite3_column_int64(stmt, 1)),
            leafCount: Int(sqlite3_column_int64(stmt, 2)),
            doneLeafCount: Int(sqlite3_column_int64(stmt, 3)),
            estimatedMinutesSum: Int(sqlite3_column_int64(stmt, 4)),
            actualMinutesSum: Int(sqlite3_column_int64(stmt, 5)),
            activeLeafCount: Int(sqlite3_column_int64(stmt, 6)),
            weightedProgressNumerator: sqlite3_column_double(stmt, 7),
            weightedProgressWeightSum: sqlite3_column_double(stmt, 8)
        )
    }

    func combineTotalRollup(groups: [TaskGroupRollup]) -> TaskGroupRollup {
        var totalCount = 0
        var leafCount = 0
        var doneLeafCount = 0
        var estSum = 0
        var actSum = 0
        var activeLeafCount = 0
        var progressNumerator = 0.0
        var progressWeightSum = 0.0
        for g in groups {
            totalCount += g.totalCount
            leafCount += g.leafCount
            doneLeafCount += g.doneLeafCount
            estSum += g.estimatedMinutesSum
            actSum += g.actualMinutesSum
            activeLeafCount += g.activeLeafCount
            progressNumerator += g.weightedProgressNumerator
            progressWeightSum += g.weightedProgressWeightSum
        }
        return TaskGroupRollup(
            groupLabel: "all",
            totalCount: totalCount,
            leafCount: leafCount,
            doneLeafCount: doneLeafCount,
            estimatedMinutesSum: estSum,
            actualMinutesSum: actSum,
            activeLeafCount: activeLeafCount,
            weightedProgressNumerator: progressNumerator,
            weightedProgressWeightSum: progressWeightSum
        )
    }

    func managementGroupSQL(
        groupBy: TaskGroupKey,
        aggCols: String,
        whereSQL: String
    ) -> (sql: String, extraBindings: [SQLiteBindValue])? {
        let groupExpr: String
        switch groupBy {
        case .owner:
            groupExpr = "COALESCE(NULLIF(t.owner, ''), '(none)')"
        case .type:
            groupExpr = "COALESCE(NULLIF(t.task_type, ''), 'task')"
        case .milestone:
            groupExpr = "COALESCE(NULLIF(t.milestone, ''), '(none)')"
        default:
            return nil
        }
        return (
            "SELECT \(groupExpr), \(aggCols) FROM tasks t \(whereSQL) GROUP BY \(groupExpr) ORDER BY \(groupExpr);",
            []
        )
    }
}
