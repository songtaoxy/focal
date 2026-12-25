import Foundation
import SQLite3

/// Incremental SQLite indexer for Path C single-task `.md` repositories and V3 multi-mount vaults.
final class PathCStoreIndexer {
    let connection: SQLiteConnection
    let stmtCache: PreparedStmtCache
    let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    struct ExistingTaskRow {
        let filePath: String
        let projectPath: String
        let treePath: String
        let fileMtime: Double
        let contentHash: String
        let isLeaf: Int64
        let projectID: String?
        let parentProjectID: String?
        let mountID: String?
        let recordKind: String
    }

    private static let sqlSelectExistingTasks = """
        SELECT anchor_id, file_path, project_path, tree_path, file_mtime, content_hash, is_leaf,
               project_id, parent_project_id, mount_id, record_kind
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
        try syncRecords(
            projects: scan.projects,
            documents: scan.taskFiles,
            mtimesByPath: scan.mtimesByPath,
            hashesByPath: scan.hashesByPath,
            beforeCommit: nil
        )
    }

    func syncRecords(
        projects: [ProjectNode],
        documents: [TaskFileDocument],
        mtimesByPath: [String: Double],
        hashesByPath: [String: String],
        beforeCommit: (() throws -> Void)?
    ) throws -> Int {
        let normalized = PathCTreeNormalizer.normalize(documents: documents)
        var projectsByPath = Dictionary(projects.map { ($0.projectPath, $0) }, uniquingKeysWith: { _, latest in latest })
        for node in normalized.nodes where projectsByPath[node.projectPath] == nil {
            let meta = normalized.recordMetaByID[node.anchorID] ?? .defaultTask
            projectsByPath[node.projectPath] = ProjectNode(
                projectPath: node.projectPath,
                projectID: meta.projectID,
                parentProjectID: meta.parentProjectID,
                mountID: meta.mountID,
                recordKind: .task
            )
        }
        let sortedProjects = projectsByPath.values.sorted { $0.projectPath < $1.projectPath }

        let existingTasks = try loadExistingTasks()
        let existingProjects = try loadExistingProjects()
        let presentAnchors = Set(normalized.nodes.map(\.anchorID.rawValue))
        let presentProjects = Set(projectsByPath.keys)
        let staleAnchors = existingTasks.keys.filter { !presentAnchors.contains($0) }
        let staleProjects = existingProjects.filter { !presentProjects.contains($0) }

        var changedNodes: [(node: TaskNode, meta: PathCRecordMetadata, mtime: Double, hash: String)] = []
        for node in normalized.nodes {
            guard let extras = node.fileExtras else { continue }
            let meta = normalized.recordMetaByID[node.anchorID] ?? .defaultTask
            let mtime = resolveMtime(filePath: extras.filePath, mountID: meta.mountID, map: mtimesByPath)
            let hash = resolveHash(filePath: extras.filePath, mountID: meta.mountID, map: hashesByPath)
            let isLeaf: Int64 = normalized.leafIDs.contains(node.anchorID) ? 1 : 0
            if let prev = existingTasks[node.anchorID.rawValue],
               prev.filePath == extras.filePath,
               prev.projectPath == node.projectPath,
               prev.treePath == extras.treePath,
               prev.fileMtime == mtime,
               prev.contentHash == hash,
               prev.isLeaf == isLeaf,
               prev.projectID == meta.projectID,
               prev.parentProjectID == meta.parentProjectID,
               prev.mountID == meta.mountID,
               prev.recordKind == meta.recordKind.rawValue {
                continue
            }
            changedNodes.append((node, meta, mtime, hash))
        }

        if changedNodes.isEmpty && staleAnchors.isEmpty && staleProjects.isEmpty && sortedProjects.isEmpty && beforeCommit == nil {
            return 0
        }

        try connection.inTransaction("IMMEDIATE") {
            try beforeCommit?()
            for proj in sortedProjects {
                let hash = resolveHash(filePath: proj.metaFilePath, mountID: proj.mountID, map: hashesByPath)
                try upsertProject(proj, hash: hash)
            }
            for anchor in staleAnchors {
                try deleteTaskRows(anchorID: anchor)
            }
            for item in changedNodes {
                try deleteTaskRows(anchorID: item.node.anchorID.rawValue)
                try insertTask(item.node, meta: item.meta, leafIDs: normalized.leafIDs, mtime: item.mtime, hash: item.hash)
                try insertMetaAndFTS(item.node)
            }
            for projPath in staleProjects {
                try stmtCache.run("DELETE FROM projects WHERE project_path = ?;", bindings: [.text(projPath)])
            }
        }
        return changedNodes.count + staleAnchors.count
    }

    func loadExistingTasks() throws -> [String: ExistingTaskRow] {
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
                    isLeaf: sqlite3_column_int64(stmt, 6),
                    projectID: SQLiteConnection.columnOptionalString(stmt, at: 7),
                    parentProjectID: SQLiteConnection.columnOptionalString(stmt, at: 8),
                    mountID: SQLiteConnection.columnOptionalString(stmt, at: 9),
                    recordKind: SQLiteConnection.columnString(stmt, at: 10)
                )
            }
            return map
        }
    }

    private func loadExistingProjects() throws -> [String] {
        try stmtCache.withStatement(Self.sqlSelectExistingProjects) { stmt, _ in
            var list: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { list.append(SQLiteConnection.columnString(stmt, at: 0)) }
            return list
        }
    }

    private func resolveMtime(filePath: String, mountID: String?, map: [String: Double]) -> Double {
        if let mountID, !mountID.isEmpty, let hit = map["\(mountID)::\(filePath)"] { return hit }
        return map[filePath] ?? 0
    }

    private func resolveHash(filePath: String, mountID: String?, map: [String: String]) -> String {
        if let mountID, !mountID.isEmpty, let hit = map["\(mountID)::\(filePath)"] { return hit }
        return map[filePath] ?? ""
    }
}
