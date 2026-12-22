import Foundation
import SQLite3

extension PathCStoreIndexer {
    private static let sqlSelectAllProjects = """
        SELECT project_path, parent_path, depth, slug, title, order_key, has_meta_file, meta_mtime, status, icon
        FROM projects
        WHERE project_path NOT LIKE '%.md'
        ORDER BY depth ASC, order_key ASC, title ASC;
        """

    private static let sqlSelectProjectTaskCounts = """
        SELECT project_path, COUNT(*)
        FROM tasks
        WHERE is_archived = 0 AND (? = 1 OR is_private = 0)
        GROUP BY project_path;
        """

    private static let sqlFetchBodyMarkdown = """
        SELECT file_path, body_markdown
        FROM tasks
        WHERE anchor_id = ?
        LIMIT 1;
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
                    metaMtime: metaMtime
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
}
