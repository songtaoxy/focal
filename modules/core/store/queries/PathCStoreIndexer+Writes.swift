import Foundation
import SQLite3

extension PathCStoreIndexer {
    private static let sqlUpsertProject = """
        INSERT INTO projects (
            project_path, area, slug, title, frontmatter_json, raw_frontmatter,
            line_ending, file_mtime, content_hash, line_count,
            parent_path, depth, order_key, has_meta_file, meta_mtime, status, icon,
            project_id, parent_project_id, mount_id, record_kind
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(project_path) DO UPDATE SET
            area = excluded.area, slug = excluded.slug, title = excluded.title,
            frontmatter_json = excluded.frontmatter_json, raw_frontmatter = excluded.raw_frontmatter,
            line_ending = excluded.line_ending, file_mtime = excluded.file_mtime,
            content_hash = excluded.content_hash, line_count = excluded.line_count,
            parent_path = excluded.parent_path, depth = excluded.depth, order_key = excluded.order_key,
            has_meta_file = excluded.has_meta_file, meta_mtime = excluded.meta_mtime,
            status = excluded.status, icon = excluded.icon,
            project_id = excluded.project_id, parent_project_id = excluded.parent_project_id,
            mount_id = excluded.mount_id, record_kind = excluded.record_kind;
        """

    private static let sqlUpsertTask = """
        INSERT OR REPLACE INTO tasks (
            anchor_id, project_path, section, line_number, indent_level, parent_anchor_id,
            is_leaf, leaf_done, leaf_est, leaf_act, status, title, notes_json, priority, priority_rank, tags_text,
            is_private, due, scheduled, done, remind, est_minutes, act_minutes,
            recurrence, custom_cols_json, raw_line,
            file_path, root_anchor_id, tree_depth, tree_path, order_key,
            body_markdown, archived_from, is_archived, file_mtime, content_hash,
            project_id, parent_project_id, mount_id, record_kind,
            code, task_type, task_subtype, owner, progress, progress_mode,
            weight, start_date, actual_start, rem_minutes,
            milestone, summary, remark, blocked_reason,
            risk, source, external_ref, management_json
        ) VALUES (
            ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?, ?,
            ?, ?, ?,
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?,
            ?, ?, ?, ?
        );
        """

    private static let sqlInsertMeta = """
        INSERT OR REPLACE INTO task_meta (anchor_id, project_path, meta_kind, meta_key, meta_value)
        VALUES (?, ?, ?, ?, ?);
        """
    private static let sqlInsertFTS = """
        INSERT INTO task_fts (anchor_id, project_path, title_indexed, notes_indexed, tags_indexed)
        VALUES (?, ?, ?, ?, ?);
        """

    func upsertProject(_ proj: ProjectNode, hash: String) throws {
        let ending = proj.lineEnding == .crlf ? "crlf" : "lf"
        let mtime = proj.hasMetaFile ? proj.metaMtime : 0
        try stmtCache.run(Self.sqlUpsertProject, bindings: [
            .text(proj.projectPath), .text(proj.area), .text(proj.slug), .text(proj.title),
            .text(encodeDictionary(proj.frontmatter)), .text(proj.rawFrontmatter),
            .text(ending), .double(mtime), .text(hash), .int(0),
            proj.parentPath.map { .text($0) } ?? .null,
            .int(Int64(proj.depth)), .text(proj.orderKey),
            .int(proj.hasMetaFile ? 1 : 0), .double(proj.metaMtime),
            .text(proj.status), proj.icon.map { .text($0) } ?? .null,
            proj.projectID.map { .text($0) } ?? .null,
            proj.parentProjectID.map { .text($0) } ?? .null,
            proj.mountID.map { .text($0) } ?? .null,
            .text(proj.recordKind.rawValue),
        ])
    }

    func deleteTaskRows(anchorID: String) throws {
        try stmtCache.run("DELETE FROM task_fts WHERE anchor_id = ?;", bindings: [.text(anchorID)])
        try stmtCache.run("DELETE FROM task_meta WHERE anchor_id = ?;", bindings: [.text(anchorID)])
        try stmtCache.run("DELETE FROM tasks WHERE anchor_id = ?;", bindings: [.text(anchorID)])
    }

    func insertTask(
        _ task: TaskNode,
        meta: PathCRecordMetadata,
        leafIDs: Set<AnchorID>,
        mtime: Double,
        hash: String
    ) throws {
        let extras = task.fileExtras
        let isTask = meta.recordKind == .task
        let isLeaf: Int64 = (isTask && leafIDs.contains(task.anchorID)) ? 1 : 0
        let leafDone: Int64 = (isLeaf == 1 && task.status == .done) ? 1 : 0
        let leafEst: Int64 = isLeaf == 1 ? Int64(task.meta.estimatedMinutes ?? 0) : 0
        let leafAct: Int64 = isLeaf == 1 ? Int64(task.meta.actualMinutes ?? 0) : 0
        let mgmt = task.meta.management
        try stmtCache.run(Self.sqlUpsertTask, bindings: [
            .text(task.anchorID.rawValue), .text(task.projectPath), .text(task.section),
            .int(Int64(task.lineNumber)), .int(Int64(task.indentLevel)),
            task.parentAnchorID.map { .text($0.rawValue) } ?? .null,
            .int(isLeaf), .int(leafDone), .int(leafEst), .int(leafAct),
            .text(task.status.rawValue), .text(task.title), .text(encodeStringArray(task.notes)),
            task.meta.priority.map { .text($0.rawValue) } ?? .null,
            .int(Int64(task.meta.priority?.rank ?? 99)),
            .text(task.meta.tags.joined(separator: " ")), .int(task.meta.isPrivate ? 1 : 0),
            task.meta.due.map { .text($0) } ?? .null, task.meta.scheduled.map { .text($0) } ?? .null,
            task.meta.done.map { .text($0) } ?? .null, task.meta.remind.map { .text($0) } ?? .null,
            task.meta.estimatedMinutes.map { .int(Int64($0)) } ?? .null,
            task.meta.actualMinutes.map { .int(Int64($0)) } ?? .null,
            task.meta.recurrence.map { .text($0) } ?? .null,
            .text(encodeDictionary(task.meta.customColumns)), .text(task.rawLine),
            .text(extras?.filePath ?? ""), extras?.rootAnchorID.map { .text($0.rawValue) } ?? .null,
            .int(Int64(extras?.treeDepth ?? task.indentLevel)),
            .text(extras?.treePath ?? ""), .text(extras?.orderKey ?? "1000"),
            .text(extras?.bodyMarkdown ?? ""), extras?.archivedFrom.map { .text($0) } ?? .null,
            .int((extras?.isArchived ?? false) ? 1 : 0), .double(mtime), .text(hash),
            meta.projectID.map { .text($0) } ?? .null, meta.parentProjectID.map { .text($0) } ?? .null,
            meta.mountID.map { .text($0) } ?? .null, .text(meta.recordKind.rawValue),
            mgmt?.code.map { .text($0) } ?? .null,
            mgmt?.type.map { .text($0.rawValue) } ?? .null,
            mgmt?.subtype.map { .text($0) } ?? .null,
            mgmt?.owner.map { .text($0) } ?? .null,
            mgmt?.progress.map { .int(Int64($0)) } ?? .null,
            mgmt?.progressMode.map { .text($0.rawValue) } ?? .null,
            mgmt?.weight.map { .double($0) } ?? .null,
            mgmt?.start.map { .text($0) } ?? .null,
            mgmt?.actualStart.map { .text($0) } ?? .null,
            mgmt?.remainingMinutes.map { .int(Int64($0)) } ?? .null,
            mgmt?.milestone.map { .text($0) } ?? .null,
            mgmt?.summary.map { .text($0) } ?? .null,
            mgmt?.remark.map { .text($0) } ?? .null,
            mgmt?.blockedReason.map { .text($0) } ?? .null,
            mgmt?.risk.map { .text($0.rawValue) } ?? .null,
            mgmt?.source.map { .text($0) } ?? .null,
            mgmt?.externalRef.map { .text($0) } ?? .null,
            .text(encodeManagement(mgmt)),
        ])
    }

    func insertMetaAndFTS(_ task: TaskNode) throws {
        let anchor = task.anchorID.rawValue
        for tag in task.meta.tags {
            try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("tag"), .text("tag"), .text(tag)])
        }
        for (key, value) in task.meta.customColumns {
            try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("col"), .text(key), .text(value)])
        }
        if let mgmt = task.meta.management {
            for member in mgmt.members {
                try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("member"), .text("member"), .text(member)])
            }
            for dep in mgmt.dependsOn {
                try stmtCache.run(Self.sqlInsertMeta, bindings: [.text(anchor), .text(task.projectPath), .text("depends_on"), .text("depends_on"), .text(dep.rawValue)])
            }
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

    private func encodeManagement(_ mgmt: TaskManagementMeta?) -> String {
        guard let mgmt, !mgmt.isEmpty, let data = try? encoder.encode(mgmt) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
