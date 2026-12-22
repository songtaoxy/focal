import Foundation
import SQLite3

/// Incremental SQLite indexer for Path C single-task `.md` repositories and `_project.md` hierarchies.
final class PathCStoreIndexer {
    private let connection: SQLiteConnection
    private let stmtCache: PreparedStmtCache
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private struct ExistingTaskRow {
        let filePath: String
        let projectPath: String
        let treePath: String
        let fileMtime: Double
        let contentHash: String
        let isLeaf: Int64
    }

    private static let sqlUpsertProject = """
        INSERT INTO projects (
            project_path, area, slug, title, frontmatter_json, raw_frontmatter,
            line_ending, file_mtime, content_hash, line_count,
            parent_path, depth, order_key, has_meta_file, meta_mtime, status, icon
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(project_path) DO UPDATE SET
            area = excluded.area,
            slug = excluded.slug,
            title = excluded.title,
            frontmatter_json = excluded.frontmatter_json,
            raw_frontmatter = excluded.raw_frontmatter,
            line_ending = excluded.line_ending,
            file_mtime = excluded.file_mtime,
            content_hash = excluded.content_hash,
            line_count = excluded.line_count,
            parent_path = excluded.parent_path,
            depth = excluded.depth,
            order_key = excluded.order_key,
            has_meta_file = excluded.has_meta_file,
            meta_mtime = excluded.meta_mtime,
            status = excluded.status,
            icon = excluded.icon;
        """

    private static let sqlUpsertTask = """
        INSERT OR REPLACE INTO tasks (
            anchor_id, project_path, section, line_number, indent_level, parent_anchor_id,
            is_leaf, leaf_done, leaf_est, leaf_act, status, title, notes_json, priority, priority_rank, tags_text,
            is_private, due, scheduled, done, remind, est_minutes, act_minutes,
            recurrence, custom_cols_json, raw_line,
            file_path, root_anchor_id, tree_depth, tree_path, order_key,
            body_markdown, archived_from, is_archived, file_mtime, content_hash
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

    private static let sqlInsertMeta = """
        INSERT OR REPLACE INTO task_meta (anchor_id, project_path, meta_kind, meta_key, meta_value)
        VALUES (?, ?, ?, ?, ?);
        """
    private static let sqlInsertFTS = """
        INSERT INTO task_fts (anchor_id, project_path, title_indexed, notes_indexed, tags_indexed)
        VALUES (?, ?, ?, ?, ?);
        """
    private static let sqlSelectExistingTasks = """
        SELECT anchor_id, file_path, project_path, tree_path, file_mtime, content_hash, is_leaf
        FROM tasks WHERE file_path != '';
        """
    private static let sqlSelectExistingProjects = """
        SELECT project_path FROM projects WHERE project_path NOT LIKE '%.md';
        """
    private static let sqlFetchFilePath = "SELECT file_path FROM tasks WHERE anchor_id = ? LIMIT 1;"

    init(connection: SQLiteConnection, stmtCache: PreparedStmtCache) {
        self.connection = connection
        self.stmtCache = stmtCache
    }

    func fetchTaskFilePath(anchorID: AnchorID) throws -> String? {
        try stmtCache.withStatement(Self.sqlFetchFilePath) { stmt, db in
            try SQLiteConnection.bind(.text(anchorID.rawValue), at: 1, to: stmt, db: db)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let path = SQLiteConnection.columnString(stmt, at: 0)
            return path.isEmpty ? nil : path
        }
    }

    func syncRepository(_ scan: PathCRepositoryScan) throws -> Int {
        let normalized = PathCTreeNormalizer.normalize(documents: scan.taskFiles)
        var projectsByPath = Dictionary(uniqueKeysWithValues: scan.projects.map { ($0.projectPath, $0) })
        for node in normalized.nodes where projectsByPath[node.projectPath] == nil {
            projectsByPath[node.projectPath] = ProjectNode(projectPath: node.projectPath)
        }
        let sortedProjects = projectsByPath.values.sorted { $0.projectPath < $1.projectPath }

        let existingTasks = try loadExistingTasks()
        let existingProjects = try loadExistingProjects()
        let presentAnchors = Set(normalized.nodes.map(\.anchorID.rawValue))
        let presentProjects = Set(projectsByPath.keys)
        let staleAnchors = existingTasks.keys.filter { !presentAnchors.contains($0) }
        let staleProjects = existingProjects.filter { !presentProjects.contains($0) }

        var changedNodes: [TaskNode] = []
        for node in normalized.nodes {
            guard let extras = node.fileExtras else { continue }
            let mtime = scan.mtimesByPath[extras.filePath] ?? 0
            let hash = scan.hashesByPath[extras.filePath] ?? ""
            let isLeaf: Int64 = normalized.leafIDs.contains(node.anchorID) ? 1 : 0
            if let prev = existingTasks[node.anchorID.rawValue],
               prev.filePath == extras.filePath,
               prev.projectPath == node.projectPath,
               prev.treePath == extras.treePath,
               prev.fileMtime == mtime,
               prev.contentHash == hash,
               prev.isLeaf == isLeaf {
                continue
            }
            changedNodes.append(node)
        }

        if changedNodes.isEmpty && staleAnchors.isEmpty && staleProjects.isEmpty && sortedProjects.isEmpty {
            return 0
        }

        try connection.inTransaction("IMMEDIATE") {
            for proj in sortedProjects {
                let ending = proj.lineEnding == .crlf ? "crlf" : "lf"
                let mtime = proj.hasMetaFile ? proj.metaMtime : 0
                let hash = scan.hashesByPath[proj.metaFilePath] ?? ""
                try stmtCache.run(Self.sqlUpsertProject, bindings: [
                    .text(proj.projectPath), .text(proj.area), .text(proj.slug), .text(proj.title),
                    .text(encodeDictionary(proj.frontmatter)), .text(proj.rawFrontmatter),
                    .text(ending), .double(mtime), .text(hash), .int(0),
                    proj.parentPath.map { .text($0) } ?? .null,
                    .int(Int64(proj.depth)), .text(proj.orderKey),
                    .int(proj.hasMetaFile ? 1 : 0), .double(proj.metaMtime),
                    .text(proj.status), proj.icon.map { .text($0) } ?? .null,
                ])
            }
            for anchor in staleAnchors {
                try deleteTaskRows(anchorID: anchor)
            }
            for node in changedNodes {
                try deleteTaskRows(anchorID: node.anchorID.rawValue)
                let mtime = node.fileExtras.flatMap { scan.mtimesByPath[$0.filePath] } ?? 0
                let hash = node.fileExtras.flatMap { scan.hashesByPath[$0.filePath] } ?? ""
                try insertTask(node, leafIDs: normalized.leafIDs, mtime: mtime, hash: hash)
                try insertMetaAndFTS(node)
            }
            for projPath in staleProjects {
                try stmtCache.run("DELETE FROM projects WHERE project_path = ?;", bindings: [.text(projPath)])
            }
        }
        return changedNodes.count + staleAnchors.count
    }

    private func loadExistingTasks() throws -> [String: ExistingTaskRow] {
        try stmtCache.withStatement(Self.sqlSelectExistingTasks) { stmt, _ in
            var map: [String: ExistingTaskRow] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = SQLiteConnection.columnString(stmt, at: 0)
                map[id] = ExistingTaskRow(
                    filePath: SQLiteConnection.columnString(stmt, at: 1),
                    projectPath: SQLiteConnection.columnString(stmt, at: 2),
                    treePath: SQLiteConnection.columnString(stmt, at: 3),
                    fileMtime: sqlite3_column_double(stmt, 4),
                    contentHash: SQLiteConnection.columnString(stmt, at: 5),
                    isLeaf: sqlite3_column_int64(stmt, 6)
                )
            }
            return map
        }
    }

    private func loadExistingProjects() throws -> [String] {
        try stmtCache.withStatement(Self.sqlSelectExistingProjects) { stmt, _ in
            var list: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                list.append(SQLiteConnection.columnString(stmt, at: 0))
            }
            return list
        }
    }

    private func deleteTaskRows(anchorID: String) throws {
        try stmtCache.run("DELETE FROM task_fts WHERE anchor_id = ?;", bindings: [.text(anchorID)])
        try stmtCache.run("DELETE FROM task_meta WHERE anchor_id = ?;", bindings: [.text(anchorID)])
        try stmtCache.run("DELETE FROM tasks WHERE anchor_id = ?;", bindings: [.text(anchorID)])
    }

    private func insertTask(_ task: TaskNode, leafIDs: Set<AnchorID>, mtime: Double, hash: String) throws {
        let extras = task.fileExtras
        let isLeaf: Int64 = leafIDs.contains(task.anchorID) ? 1 : 0
        let leafDone: Int64 = (isLeaf == 1 && task.status == .done) ? 1 : 0
        let leafEst: Int64 = isLeaf == 1 ? Int64(task.meta.estimatedMinutes ?? 0) : 0
        let leafAct: Int64 = isLeaf == 1 ? Int64(task.meta.actualMinutes ?? 0) : 0
        let bindings: [SQLiteBindValue] = [
            .text(task.anchorID.rawValue), .text(task.projectPath), .text(task.section),
            .int(Int64(task.lineNumber)), .int(Int64(task.indentLevel)),
            task.parentAnchorID.map { .text($0.rawValue) } ?? .null,
            .int(isLeaf), .int(leafDone), .int(leafEst), .int(leafAct),
            .text(task.status.rawValue), .text(task.title), .text(encodeStringArray(task.notes)),
            task.meta.priority.map { .text($0.rawValue) } ?? .null,
            .int(Int64(task.meta.priority?.rank ?? 99)),
            .text(task.meta.tags.joined(separator: " ")),
            .int(task.meta.isPrivate ? 1 : 0),
            task.meta.due.map { .text($0) } ?? .null,
            task.meta.scheduled.map { .text($0) } ?? .null,
            task.meta.done.map { .text($0) } ?? .null,
            task.meta.remind.map { .text($0) } ?? .null,
            task.meta.estimatedMinutes.map { .int(Int64($0)) } ?? .null,
            task.meta.actualMinutes.map { .int(Int64($0)) } ?? .null,
            task.meta.recurrence.map { .text($0) } ?? .null,
            .text(encodeDictionary(task.meta.customColumns)), .text(task.rawLine),
            .text(extras?.filePath ?? ""),
            extras?.rootAnchorID.map { .text($0.rawValue) } ?? .null,
            .int(Int64(extras?.treeDepth ?? task.indentLevel)),
            .text(extras?.treePath ?? ""), .text(extras?.orderKey ?? "1000"),
            .text(extras?.bodyMarkdown ?? ""),
            extras?.archivedFrom.map { .text($0) } ?? .null,
            .int((extras?.isArchived ?? false) ? 1 : 0),
            .double(mtime), .text(hash),
        ]
        try stmtCache.run(Self.sqlUpsertTask, bindings: bindings)
    }

    private func insertMetaAndFTS(_ task: TaskNode) throws {
        let anchor = task.anchorID.rawValue
        for tag in task.meta.tags {
            try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("tag"), .text("tag"), .text(tag)])
        }
        for (key, value) in task.meta.customColumns {
            try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("col"), .text(key), .text(value)])
        }
        try stmtCache.run(Self.sqlInsertFTS, bindings: [
            .text(anchor), .text(task.projectPath),
            .text(FTS5TokenizerBridge.tokenizeForIndex(task.title)),
            .text(FTS5TokenizerBridge.tokenizeForIndex(task.notes.joined(separator: " "))),
            .text(FTS5TokenizerBridge.tokenizeForIndex(task.meta.tags.joined(separator: " "))),
        ])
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
