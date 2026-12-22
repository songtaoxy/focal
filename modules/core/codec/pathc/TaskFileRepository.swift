import Foundation

/// Scan result for a complete Path C repository (`inbox/`, hierarchical `areas/`, flat `archive/YYYY-MM/`).
public struct PathCRepositoryScan: Sendable {
    public let projects: [ProjectNode]
    public let taskFiles: [TaskFileDocument]
    public let mtimesByPath: [String: Double]
    public let hashesByPath: [String: String]

    public init(
        projects: [ProjectNode],
        taskFiles: [TaskFileDocument],
        mtimesByPath: [String: Double],
        hashesByPath: [String: String]
    ) {
        self.projects = projects
        self.taskFiles = taskFiles
        self.mtimesByPath = mtimesByPath
        self.hashesByPath = hashesByPath
    }
}

/// Atomic single-task `.md` file operations for Path C repositories (no external deps).
public struct TaskFileRepository: Sendable {
    public let repoRoot: URL
    public let archiveDir: String
    private let generator: CrockfordBase32Generator

    public init(
        repoRoot: URL,
        archiveDir: String = "archive",
        generator: CrockfordBase32Generator = CrockfordBase32Generator()
    ) {
        self.repoRoot = repoRoot
        self.archiveDir = archiveDir
        self.generator = generator
    }

    /// Creates a new `<slug>--<id>.md` file inside `projectPath`.
    @discardableResult
    public func createTask(
        title: String,
        projectPath: String = "inbox",
        anchorID: AnchorID? = nil,
        parentAnchorID: AnchorID? = nil,
        section: String = "",
        orderKey: String = "1000",
        status: TaskStatus = .todo,
        meta: InlineMeta = .empty,
        bodyMarkdown: String = "",
        timestamp: String? = nil
    ) throws -> TaskFileDocument {
        let dir = ProjectNode.normalizePath(projectPath)
        let id = anchorID ?? generator.generate()
        let fileName = TaskTreeKeys.fileName(title: title, anchorID: id)
        let relPath = dir.isEmpty ? fileName : "\(dir)/\(fileName)"
        let url = try safeURL(relPath)
        if FileManager.default.fileExists(atPath: url.path) {
            throw PathCCodecError.fileAlreadyExists(relPath)
        }
        let doc = TaskFileDocument(
            anchorID: id, filePath: relPath, projectPath: dir, parentAnchorID: parentAnchorID,
            section: section, orderKey: orderKey, status: status, title: title,
            meta: meta, bodyMarkdown: bodyMarkdown, created: timestamp, updated: timestamp
        )
        try writeAtomic(TaskFrontmatterCodec.serialize(doc), to: url)
        return doc
    }

    /// Applies a lossless Frontmatter patch to a task file without disturbing untouched body bytes.
    @discardableResult
    public func patchTask(relativePath: String, patch: TaskFilePatch) throws -> TaskFileDocument {
        let url = try safeURL(relativePath)
        let data = try Data(contentsOf: url)
        let patched = try TaskFrontmatterCodec.applyPatch(patch, to: data, filePath: relativePath)
        try writeAtomic(patched, to: url)
        return try TaskFrontmatterCodec.parse(data: patched, filePath: relativePath)
    }

    /// Reparents and/or reorders a task purely by Frontmatter update (zero directory move).
    @discardableResult
    public func reparentTask(relativePath: String, newParent: AnchorID?, newOrderKey: String? = nil) throws -> TaskFileDocument {
        try patchTask(relativePath: relativePath, patch: TaskFilePatch(newParent: .some(newParent), newOrderKey: newOrderKey))
    }

    /// Deletes a single task `.md` file.
    public func deleteTask(relativePath: String) throws {
        let url = try safeURL(relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Atomically moves a task and all `parent`-linked descendants into `targetProjectPath`.
    @discardableResult
    public func moveTaskTree(
        rootAnchorID: AnchorID,
        toProjectPath targetProjectPath: String,
        allTasks: [TaskFileDocument]
    ) throws -> [(from: String, to: String)] {
        let targetDir = ProjectNode.normalizePath(targetProjectPath)
        let subtree = collectSubtree(rootAnchorID: rootAnchorID, from: allTasks)
        guard !subtree.isEmpty else { throw PathCCodecError.taskNotFound(rootAnchorID) }
        var moves: [(from: String, to: String)] = []
        let fm = FileManager.default
        for item in subtree {
            let destRel = targetDir.isEmpty ? item.fileName : "\(targetDir)/\(item.fileName)"
            if destRel == item.filePath { continue }
            let srcURL = try safeURL(item.filePath)
            let dstURL = try safeURL(destRel)
            try fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dstURL.path) { try fm.removeItem(at: dstURL) }
            try fm.moveItem(at: srcURL, to: dstURL)
            moves.append((item.filePath, destRel))
        }
        return moves
    }

    /// Archives a task subtree into flat `archive/YYYY-MM/<fileName>` with `archived_from` recorded.
    @discardableResult
    public func archiveTaskTree(
        rootAnchorID: AnchorID,
        monthKey: String,
        allTasks: [TaskFileDocument]
    ) throws -> [String] {
        let subtree = collectSubtree(rootAnchorID: rootAnchorID, from: allTasks)
        guard !subtree.isEmpty else { throw PathCCodecError.taskNotFound(rootAnchorID) }
        var archivedPaths: [String] = []
        let fm = FileManager.default
        for item in subtree {
            let destRel = TaskTreeKeys.archivePath(archiveDir: archiveDir, month: monthKey, fileName: item.fileName)
            let srcURL = try safeURL(item.filePath)
            let dstURL = try safeURL(destRel)
            let patched = try TaskFrontmatterCodec.applyPatch(
                TaskFilePatch(newArchivedFrom: item.projectPath),
                to: try Data(contentsOf: srcURL),
                filePath: destRel
            )
            try writeAtomic(patched, to: dstURL)
            if dstURL.standardizedFileURL != srcURL.standardizedFileURL { try fm.removeItem(at: srcURL) }
            archivedPaths.append(destRel)
        }
        return archivedPaths
    }

    /// Restores an archived task back to its `archived_from` project directory.
    @discardableResult
    public func restoreArchivedTask(relativePath: String, fallbackProjectPath: String = "inbox") throws -> String {
        let srcURL = try safeURL(relativePath)
        let data = try Data(contentsOf: srcURL)
        let doc = try TaskFrontmatterCodec.parse(data: data, filePath: relativePath)
        let targetDir = ProjectNode.normalizePath(doc.archivedFrom ?? fallbackProjectPath)
        let destRel = targetDir.isEmpty ? doc.fileName : "\(targetDir)/\(doc.fileName)"
        let dstURL = try safeURL(destRel)
        let patched = try TaskFrontmatterCodec.applyPatch(
            TaskFilePatch(clearArchivedFrom: true),
            to: data,
            filePath: destRel
        )
        try writeAtomic(patched, to: dstURL)
        if dstURL.standardizedFileURL != srcURL.standardizedFileURL {
            try FileManager.default.removeItem(at: srcURL)
        }
        return destRel
    }

    /// Completes a recurring task in place (clears `rec`) and spawns the next occurrence sibling file.
    public func completeRecurringTask(
        relativePath: String,
        completionDate: FocalCalendarDate
    ) throws -> (completed: TaskFileDocument, next: TaskFileDocument?) {
        let current = try TaskFrontmatterCodec.parse(data: Data(contentsOf: safeURL(relativePath)), filePath: relativePath)
        let completed = try patchTask(
            relativePath: relativePath,
            patch: TaskFilePatch(newStatus: .done, newDone: completionDate.isoString, clearRecurrence: true)
        )
        guard let recRaw = current.meta.recurrence, let rule = RecurrenceRule.parse(recRaw) else {
            return (completed, nil)
        }
        let baseDate = current.meta.due.flatMap(FocalCalendarDate.init(isoString:)) ?? completionDate
        let nextDue = rule.nextDate(from: baseDate)
        let nextSched = current.meta.scheduled.flatMap(FocalCalendarDate.init(isoString:)).map {
            rule.nextDate(from: $0).isoString
        }
        let nextMeta = InlineMeta(
            priority: current.meta.priority, tags: current.meta.tags, isPrivate: current.meta.isPrivate,
            due: nextDue.isoString, scheduled: nextSched, remind: current.meta.remind,
            estimatedMinutes: current.meta.estimatedMinutes, recurrence: recRaw, customColumns: current.meta.customColumns
        )
        let nextDoc = try createTask(
            title: current.title, projectPath: current.projectPath, parentAnchorID: current.parentAnchorID,
            section: current.section, orderKey: TaskTreeKeys.orderKeyBetween(current.orderKey, nil),
            status: .todo, meta: nextMeta, bodyMarkdown: current.bodyMarkdown
        )
        return (completed, nextDoc)
    }
}
