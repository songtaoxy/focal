import Foundation
import SQLite3

/// Incremental document indexer using `(file_mtime, content_hash)` change detection.
/// Precomputes `is_leaf` per task on ingest to prevent parent-child double counting.
final class IncrementalIndexer {
    private let connection: SQLiteConnection
    private let stmtCache: PreparedStmtCache
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let sqlCheckProject =
        "SELECT file_mtime, content_hash FROM projects WHERE project_path = ?;"
    private static let sqlUpsertProject = """
        INSERT INTO projects (
            project_path, area, slug, title, frontmatter_json, raw_frontmatter,
            line_ending, file_mtime, content_hash, line_count
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(project_path) DO UPDATE SET
            area = excluded.area,
            slug = excluded.slug,
            title = excluded.title,
            frontmatter_json = excluded.frontmatter_json,
            raw_frontmatter = excluded.raw_frontmatter,
            line_ending = excluded.line_ending,
            file_mtime = excluded.file_mtime,
            content_hash = excluded.content_hash,
            line_count = excluded.line_count;
        """
    private static let sqlDeleteProjectFTS = "DELETE FROM task_fts WHERE project_path = ?;"
    private static let sqlDeleteProjectMeta = "DELETE FROM task_meta WHERE project_path = ?;"
    private static let sqlDeleteProjectTasks = "DELETE FROM tasks WHERE project_path = ?;"
    private static let sqlDeleteProject = "DELETE FROM projects WHERE project_path = ?;"

    private static let sqlInsertTask = """
        INSERT OR REPLACE INTO tasks (
            anchor_id, project_path, section, line_number, indent_level, parent_anchor_id,
            is_leaf, leaf_done, leaf_est, leaf_act, status, title, notes_json, priority, priority_rank, tags_text,
            is_private, due, scheduled, done, remind, est_minutes, act_minutes,
            recurrence, custom_cols_json, raw_line
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
    private static let sqlInsertMeta = """
        INSERT OR REPLACE INTO task_meta (anchor_id, project_path, meta_kind, meta_key, meta_value)
        VALUES (?, ?, ?, ?, ?);
        """
    private static let sqlInsertFTS = """
        INSERT INTO task_fts (anchor_id, project_path, title_indexed, notes_indexed, tags_indexed)
        VALUES (?, ?, ?, ?, ?);
        """

    init(connection: SQLiteConnection, stmtCache: PreparedStmtCache) {
        self.connection = connection
        self.stmtCache = stmtCache
    }

    func upsertDocument(
        _ document: ParsedDocument,
        fileMtime: Double,
        contentHash: String
    ) throws -> Bool {
        let projectPath = document.header.relativePath
        if try isUnchanged(projectPath: projectPath, fileMtime: fileMtime, contentHash: contentHash) {
            return false
        }

        var parentIDs = Set<String>()
        parentIDs.reserveCapacity(document.tasks.count / 4)
        for task in document.tasks {
            if let parent = task.parentAnchorID {
                parentIDs.insert(parent.rawValue)
            }
        }

        let fmJSON = encodeDictionary(document.header.frontmatter)
        let ending = document.lineEnding == .crlf ? "crlf" : "lf"

        try connection.inTransaction("IMMEDIATE") {
            try stmtCache.run(Self.sqlUpsertProject, bindings: [
                .text(projectPath),
                .text(document.header.area),
                .text(document.header.slug),
                .text(document.header.title),
                .text(fmJSON),
                .text(document.header.rawFrontmatter),
                .text(ending),
                .double(fileMtime),
                .text(contentHash),
                .int(Int64(document.lineCount)),
            ])

            try stmtCache.run(Self.sqlDeleteProjectFTS, bindings: [.text(projectPath)])
            try stmtCache.run(Self.sqlDeleteProjectMeta, bindings: [.text(projectPath)])
            try stmtCache.run(Self.sqlDeleteProjectTasks, bindings: [.text(projectPath)])

            try insertTasksBatch(document.tasks, projectPath: projectPath, parentIDs: parentIDs)
            try insertMetaAndFTSBatch(document.tasks, projectPath: projectPath)
        }
        return true
    }

    func deleteDocument(projectPath: String) throws {
        try connection.inTransaction("IMMEDIATE") {
            try stmtCache.run(Self.sqlDeleteProjectFTS, bindings: [.text(projectPath)])
            try stmtCache.run(Self.sqlDeleteProjectMeta, bindings: [.text(projectPath)])
            try stmtCache.run(Self.sqlDeleteProjectTasks, bindings: [.text(projectPath)])
            try stmtCache.run(Self.sqlDeleteProject, bindings: [.text(projectPath)])
        }
    }

    private func isUnchanged(projectPath: String, fileMtime: Double, contentHash: String) throws -> Bool {
        try stmtCache.withStatement(Self.sqlCheckProject) { stmt, db in
            try SQLiteConnection.bind(.text(projectPath), at: 1, to: stmt, db: db)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
            let storedMtime = sqlite3_column_double(stmt, 0)
            let storedHash = SQLiteConnection.columnString(stmt, at: 1)
            return storedMtime == fileMtime && storedHash == contentHash
        }
    }

    private func insertTasksBatch(
        _ tasks: [TaskNode],
        projectPath: String,
        parentIDs: Set<String>
    ) throws {
        try stmtCache.withStatement(Self.sqlInsertTask) { stmt, db in
            for task in tasks {
                let isLeaf: Int64 = parentIDs.contains(task.anchorID.rawValue) ? 0 : 1
                let leafDone: Int64 = (isLeaf == 1 && task.status == .done) ? 1 : 0
                let leafEst: Int64 = isLeaf == 1 ? Int64(task.meta.estimatedMinutes ?? 0) : 0
                let leafAct: Int64 = isLeaf == 1 ? Int64(task.meta.actualMinutes ?? 0) : 0
                let notesJSON = encodeStringArray(task.notes)
                let colsJSON = encodeDictionary(task.meta.customColumns)
                let tagsText = task.meta.tags.joined(separator: " ")

                let bindings: [SQLiteBindValue] = [
                    .text(task.anchorID.rawValue),
                    .text(projectPath),
                    .text(task.section),
                    .int(Int64(task.lineNumber)),
                    .int(Int64(task.indentLevel)),
                    task.parentAnchorID.map { .text($0.rawValue) } ?? .null,
                    .int(isLeaf),
                    .int(leafDone),
                    .int(leafEst),
                    .int(leafAct),
                    .text(task.status.rawValue),
                    .text(task.title),
                    .text(notesJSON),
                    task.meta.priority.map { .text($0.rawValue) } ?? .null,
                    .int(Int64(task.meta.priority?.rank ?? 99)),
                    .text(tagsText),
                    .int(task.meta.isPrivate ? 1 : 0),
                    task.meta.due.map { .text($0) } ?? .null,
                    task.meta.scheduled.map { .text($0) } ?? .null,
                    task.meta.done.map { .text($0) } ?? .null,
                    task.meta.remind.map { .text($0) } ?? .null,
                    task.meta.estimatedMinutes.map { .int(Int64($0)) } ?? .null,
                    task.meta.actualMinutes.map { .int(Int64($0)) } ?? .null,
                    task.meta.recurrence.map { .text($0) } ?? .null,
                    .text(colsJSON),
                    .text(task.rawLine),
                ]
                try stmtCache.bindAll(bindings, to: stmt, db: db)
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw SQLiteError.executionFailed(
                        context: "insert task \(task.anchorID.rawValue)",
                        code: rc,
                        message: String(cString: sqlite3_errmsg(db))
                    )
                }
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
            }
        }
    }

    private func insertMetaAndFTSBatch(_ tasks: [TaskNode], projectPath: String) throws {
        try stmtCache.withStatement(Self.sqlInsertMeta) { stmt, db in
            for task in tasks {
                let anchor = task.anchorID.rawValue
                for tag in task.meta.tags {
                    try stepMeta(stmt, db: db, anchor: anchor, project: projectPath, kind: "tag", key: "tag", value: tag)
                }
                for (key, value) in task.meta.customColumns {
                    try stepMeta(stmt, db: db, anchor: anchor, project: projectPath, kind: "col", key: key, value: value)
                }
            }
        }

        try stmtCache.withStatement(Self.sqlInsertFTS) { stmt, db in
            for task in tasks {
                let notesJoined = task.notes.joined(separator: " ")
                let tagsJoined = task.meta.tags.joined(separator: " ")
                let bindings: [SQLiteBindValue] = [
                    .text(task.anchorID.rawValue),
                    .text(projectPath),
                    .text(FTS5TokenizerBridge.tokenizeForIndex(task.title)),
                    .text(FTS5TokenizerBridge.tokenizeForIndex(notesJoined)),
                    .text(FTS5TokenizerBridge.tokenizeForIndex(tagsJoined)),
                ]
                try stmtCache.bindAll(bindings, to: stmt, db: db)
                let rc = sqlite3_step(stmt)
                guard rc == SQLITE_DONE else {
                    throw SQLiteError.executionFailed(
                        context: "insert fts \(task.anchorID.rawValue)",
                        code: rc,
                        message: String(cString: sqlite3_errmsg(db))
                    )
                }
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
            }
        }
    }

    private func stepMeta(
        _ stmt: OpaquePointer,
        db: OpaquePointer,
        anchor: String,
        project: String,
        kind: String,
        key: String,
        value: String
    ) throws {
        try stmtCache.bindAll(
            [.text(anchor), .text(project), .text(kind), .text(key), .text(value)],
            to: stmt,
            db: db
        )
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE else {
            throw SQLiteError.executionFailed(
                context: "insert task_meta \(anchor)",
                code: rc,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    private func encodeDictionary(_ dict: [String: String]) -> String {
        guard !dict.isEmpty, let data = try? encoder.encode(dict) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func encodeStringArray(_ items: [String]) -> String {
        guard !items.isEmpty, let data = try? encoder.encode(items) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
