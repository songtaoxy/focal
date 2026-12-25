import Foundation
import SQLite3

extension PathCStoreIndexer {
    private static let sqlUpsertMount = """
        INSERT INTO vault_mounts (
            mount_id, vault_id, name, root_path, is_primary, is_read_only, is_icloud_backed, bookmark_key, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(mount_id) DO UPDATE SET
            vault_id = excluded.vault_id,
            name = excluded.name,
            root_path = excluded.root_path,
            is_primary = excluded.is_primary,
            is_read_only = excluded.is_read_only,
            is_icloud_backed = excluded.is_icloud_backed,
            bookmark_key = excluded.bookmark_key,
            updated_at = excluded.updated_at;
        """

    private static let sqlUpsertIgnored = """
        INSERT INTO ignored_files_cache (
            absolute_path, mount_id, file_mtime, file_size, updated_at
        ) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(absolute_path) DO UPDATE SET
            mount_id = excluded.mount_id,
            file_mtime = excluded.file_mtime,
            file_size = excluded.file_size,
            updated_at = excluded.updated_at;
        """

    private static let sqlCountActiveTaskChildren = """
        SELECT COUNT(*) FROM tasks
        WHERE parent_anchor_id = ? AND record_kind = 'task' AND is_archived = 0;
        """

    /// Syncs a multi-mount `VaultScanResult`, persisting mounts and `ignored_files_cache` atomically.
    func syncVaultScan(vault: VaultDescriptor, scan: VaultScanResult, hashesByPath: [String: String] = [:]) throws -> Int {
        let resolvedProjects = scan.projectTree.map { entry -> ProjectNode in
            let node = entry.node
            return ProjectNode(
                projectPath: node.projectPath,
                parentPath: node.parentPath,
                depth: entry.resolvedDepth,
                slug: node.slug,
                title: node.title,
                status: node.status,
                orderKey: node.orderKey,
                icon: node.icon,
                customColumns: node.customColumns,
                bodyMarkdown: node.bodyMarkdown,
                hasMetaFile: node.hasMetaFile,
                metaMtime: node.metaMtime,
                frontmatter: node.frontmatter,
                lineEnding: node.lineEnding,
                rawFrontmatter: node.rawFrontmatter,
                projectID: node.projectID,
                parentProjectID: entry.resolvedParentID ?? node.parentProjectID,
                mountID: node.mountID,
                recordKind: node.recordKind
            )
        }

        return try syncRecords(
            projects: resolvedProjects,
            documents: scan.records,
            mtimesByPath: scan.mtimesByPath,
            hashesByPath: hashesByPath,
            beforeCommit: { [self] in
                try writeVaultMounts(vault)
                try writeNegativeCache(scan.negativeCache, vault: vault)
            }
        )
    }

    /// Persists vault mount metadata and removes stale mounts for the same `vault.id`.
    func syncVaultMounts(_ vault: VaultDescriptor) throws {
        try connection.inTransaction("IMMEDIATE") {
            try writeVaultMounts(vault)
        }
    }

    /// Replaces `ignored_files_cache` rows with the supplied `NegativeMtimeCache` snapshot.
    func saveNegativeCache(_ cache: NegativeMtimeCache, vault: VaultDescriptor) throws {
        try connection.inTransaction("IMMEDIATE") {
            try writeNegativeCache(cache, vault: vault)
        }
    }

    /// Updates SQLite immediately after promoting a `clip: Y` Markdown file to `task: Y`.
    func promoteClipToTask(document: TaskFileDocument, fileMtime: Double = 0, contentHash: String = "") throws {
        let promotedMeta = PathCRecordMetadata(
            projectID: document.projectID,
            parentProjectID: document.parentProjectID,
            mountID: document.mountID,
            recordKind: .task
        )
        let childCount = try stmtCache.withStatement(Self.sqlCountActiveTaskChildren) { stmt, db in
            try SQLiteConnection.bind(.text(document.anchorID.rawValue), at: 1, to: stmt, db: db)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return Int64(0) }
            return sqlite3_column_int64(stmt, 0)
        }
        let leafIDs: Set<AnchorID> = childCount == 0 ? [document.anchorID] : []
        let node = document.toTaskNode(treeDepth: 0, treePath: "/\(document.anchorID.rawValue)")

        try connection.inTransaction("IMMEDIATE") {
            try stmtCache.run(
                """
                INSERT OR IGNORE INTO projects (
                    project_path, area, slug, title, frontmatter_json, raw_frontmatter,
                    line_ending, file_mtime, content_hash, line_count,
                    project_id, parent_project_id, mount_id, record_kind
                ) VALUES (?, ?, ?, ?, '', '', 'lf', 0, '', 0, ?, ?, ?, 'task');
                """,
                bindings: [
                    .text(document.projectPath),
                    .text(ProjectNode(projectPath: document.projectPath).area),
                    .text(ProjectNode(projectPath: document.projectPath).slug),
                    .text(ProjectNode(projectPath: document.projectPath).title),
                    document.projectID.map { .text($0) } ?? .null,
                    document.parentProjectID.map { .text($0) } ?? .null,
                    document.mountID.map { .text($0) } ?? .null,
                ]
            )
            try deleteTaskRows(anchorID: document.anchorID.rawValue)
            try insertTask(node, meta: promotedMeta, leafIDs: leafIDs, mtime: fileMtime, hash: contentHash)
            try insertMetaAndFTS(node)
            if let parentID = document.parentAnchorID {
                try stmtCache.run(
                    "UPDATE tasks SET is_leaf = 0, leaf_done = 0, leaf_est = 0, leaf_act = 0 WHERE anchor_id = ?;",
                    bindings: [.text(parentID.rawValue)]
                )
            }
        }
    }

    private func writeVaultMounts(_ vault: VaultDescriptor) throws {
        let now = Date().timeIntervalSince1970
        let activeIDs = Set(vault.mounts.map(\.id))
        let existingIDs = try stmtCache.withStatement("SELECT mount_id FROM vault_mounts WHERE vault_id = ?;") { stmt, db in
            try SQLiteConnection.bind(.text(vault.id), at: 1, to: stmt, db: db)
            var ids: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                ids.append(SQLiteConnection.columnString(stmt, at: 0))
            }
            return ids
        }
        for staleID in existingIDs where !activeIDs.contains(staleID) {
            try stmtCache.run("DELETE FROM vault_mounts WHERE mount_id = ?;", bindings: [.text(staleID)])
        }
        for mount in vault.mounts {
            try stmtCache.run(Self.sqlUpsertMount, bindings: [
                .text(mount.id),
                .text(vault.id),
                .text(mount.name),
                .text(mount.path),
                .int(mount.isPrimary ? 1 : 0),
                .int(mount.isReadOnly ? 1 : 0),
                .int(mount.isICloudBacked ? 1 : 0),
                mount.bookmarkKey.map { .text($0) } ?? .null,
                .double(now),
            ])
        }
    }

    private func writeNegativeCache(_ cache: NegativeMtimeCache, vault: VaultDescriptor) throws {
        let now = Date().timeIntervalSince1970
        let normalizedMounts = vault.mounts
            .map { mount -> (id: String, root: String) in
                let std = URL(fileURLWithPath: mount.path, isDirectory: true)
                    .resolvingSymlinksInPath()
                    .standardizedFileURL.path
                return (mount.id, std.hasSuffix("/") ? std : std + "/")
            }
            .sorted { $0.root.count > $1.root.count }

        try stmtCache.run("DELETE FROM ignored_files_cache;")
        for (absPath, entry) in cache.allEntries {
            let mountID = normalizedMounts.first { absPath.hasPrefix($0.root) }?.id ?? ""
            try stmtCache.run(Self.sqlUpsertIgnored, bindings: [
                .text(absPath),
                .text(mountID),
                .double(entry.mtime),
                .int(entry.size),
                .double(now),
            ])
        }
    }
}
