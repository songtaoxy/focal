import Foundation
import FocalCore

/// Input draft used to create a Path C single-task `.md` file (or legacy inline line if explicitly targeted).
public struct TaskCreateDraft: Sendable, Equatable {
    public let title: String
    public let status: TaskStatus
    public let priority: Priority?
    public let due: String?
    public let estimatedMinutes: Int?
    public let actualMinutes: Int?
    public let tags: [String]
    public let customColumns: [String: String]
    public let relativeFilePath: String
    public let projectPath: String?
    public let parentAnchorID: AnchorID?
    public let bodyMarkdown: String

    public init(
        title: String,
        status: TaskStatus = .todo,
        priority: Priority? = nil,
        due: String? = nil,
        estimatedMinutes: Int? = nil,
        actualMinutes: Int? = nil,
        tags: [String] = [],
        customColumns: [String: String] = [:],
        relativeFilePath: String = "",
        projectPath: String? = nil,
        parentAnchorID: AnchorID? = nil,
        bodyMarkdown: String = ""
    ) {
        self.title = title
        self.status = status
        self.priority = priority
        self.due = due
        self.estimatedMinutes = estimatedMinutes
        self.actualMinutes = actualMinutes
        self.tags = tags
        self.customColumns = customColumns
        self.relativeFilePath = relativeFilePath
        self.projectPath = projectPath
        self.parentAnchorID = parentAnchorID
        self.bodyMarkdown = bodyMarkdown
    }
}

public extension SpaceSession {
    func fetchTask(anchorID: AnchorID) async throws -> TaskNode? {
        try await store.fetchTask(anchorID: anchorID)
    }

    /// Returns available Path C project directories (always including `inbox`), plus any legacy `.md` files.
    func indexedMarkdownPaths() async -> [String] {
        var paths = Set<String>(["inbox"])
        if let data = try? await store.fetchProjectsWithCounts(includePrivate: true) {
            for project in data.projects {
                let norm = ProjectNode.normalizePath(project.projectPath)
                if !norm.isEmpty { paths.insert(norm) }
            }
        }
        for file in Self.collectMarkdownFiles(under: repoRootURL) where !Self.isPathCManagedMarkdown(file.relativePath) {
            paths.insert(file.relativePath)
        }
        return paths.sorted()
    }

    /// Applies a targeted patch to a Path C single-task `.md` file (Frontmatter only, body untouched) or legacy line.
    @discardableResult
    func patchTask(
        _ patch: TaskLinePatch,
        scope: String = "default",
        label: String? = nil
    ) async throws -> ByteUndoEntry {
        guard let task = try await store.fetchTask(anchorID: patch.anchorID) else {
            throw SpaceSessionError.taskNotFound(patch.anchorID)
        }
        let entryLabel = label ?? Self.describePatch(patch)
        if let relPath = try await fetchPathCTaskFilePath(anchorID: patch.anchorID) {
            let filePatch = TaskFilePatch(
                newTitle: patch.newTitle, newStatus: patch.newStatus,
                newPriority: patch.newPriority, clearPriority: patch.clearPriority,
                newTags: patch.newTags, newDue: patch.newDue, clearDue: patch.clearDue,
                newDone: patch.newDone, clearDone: patch.clearDone,
                newEstimatedMinutes: patch.newEstimatedMinutes, clearEstimatedMinutes: patch.clearEstimatedMinutes,
                newActualMinutes: patch.newActualMinutes, clearActualMinutes: patch.clearActualMinutes,
                customColumnUpdates: patch.customColumnUpdates
            )
            let before = try await pathCUndo.readBytes(relativePath: relPath)
            _ = try TaskFileRepository(repoRoot: repoRootURL).patchTask(relativePath: relPath, patch: filePatch)
            let after = try await pathCUndo.readBytes(relativePath: relPath)
            let entry = PathCFileUndoEntry(
                label: entryLabel, scope: scope,
                mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: after)]
            )
            await pathCUndo.record(entry)
            recordUndoSource(.pathC)
            _ = try await syncPathCRepository()
            return entry.toSummaryEntry(anchorID: patch.anchorID)
        }
        await bindReindexHandlerForEditing()
        let entry = try await undoController.applyAndRecord(
            patches: [patch], relativeFilePath: task.projectPath, scope: scope, label: entryLabel
        )
        recordUndoSource(.byte)
        return entry
    }

    /// Creates a Path C `<slug>--<id>.md` file (defaulting to `inbox/`), or appends a legacy line if explicitly targeted.
    @discardableResult
    func createTask(
        _ draft: TaskCreateDraft,
        scope: String = "default"
    ) async throws -> (anchorID: AnchorID, entry: ByteUndoEntry) {
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { throw SpaceSessionError.emptyTaskTitle }
        let rawRel = draft.relativeFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitLegacyFile = draft.projectPath == nil
            && draft.parentAnchorID == nil
            && draft.bodyMarkdown.isEmpty
            && rawRel.lowercased().hasSuffix(".md")
            && rawRel != "inbox.md"
        if explicitLegacyFile {
            let validatedPath: String
            do { validatedPath = try AtomicFileWriter.validateRelativePath(rawRel) }
            catch { throw SpaceSessionError.invalidRelativePath(rawRel) }
            await bindReindexHandlerForEditing()
            let anchorID = codec.generateAnchorID()
            let line = TaskDocumentMutator.formatTaskLine(
                status: draft.status, title: trimmedTitle, priority: draft.priority, due: draft.due,
                estimatedMinutes: draft.estimatedMinutes, actualMinutes: draft.actualMinutes,
                tags: draft.tags, customColumns: draft.customColumns, anchorID: anchorID
            )
            let entry = try await undoController.appendTaskLine(
                anchorID: anchorID, lineContent: line, relativeFilePath: validatedPath,
                scope: scope, label: "新建任务：\(trimmedTitle)"
            )
            recordUndoSource(.byte)
            return (anchorID, entry)
        }
        let targetDirRaw = draft.projectPath ?? (rawRel.hasSuffix(".md") ? "" : rawRel)
        let normalizedDir = ProjectNode.normalizePath(targetDirRaw)
        let targetProject = normalizedDir.isEmpty ? "inbox" : normalizedDir
        let anchorID = codec.generateAnchorID()
        let meta = InlineMeta(
            priority: draft.priority, tags: draft.tags, isPrivate: draft.tags.contains("#private"),
            due: draft.due, estimatedMinutes: draft.estimatedMinutes, actualMinutes: draft.actualMinutes,
            customColumns: draft.customColumns
        )
        let doc = try TaskFileRepository(repoRoot: repoRootURL).createTask(
            title: trimmedTitle, projectPath: targetProject, anchorID: anchorID,
            parentAnchorID: draft.parentAnchorID, status: draft.status, meta: meta,
            bodyMarkdown: draft.bodyMarkdown
        )
        let after = try await pathCUndo.readBytes(relativePath: doc.filePath)
        let entry = PathCFileUndoEntry(
            label: "新建任务：\(trimmedTitle)",
            scope: scope,
            mutations: [PathCFileMutation(relativePath: doc.filePath, beforeBytes: nil, afterBytes: after)]
        )
        await pathCUndo.record(entry)
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return (anchorID, entry.toSummaryEntry(anchorID: anchorID))
    }

    @discardableResult
    func removeTask(anchorID: AnchorID, scope: String = "default") async throws -> ByteUndoEntry {
        guard let task = try await store.fetchTask(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        if let relPath = try await fetchPathCTaskFilePath(anchorID: anchorID) {
            let before = try await pathCUndo.readBytes(relativePath: relPath)
            try TaskFileRepository(repoRoot: repoRootURL).deleteTask(relativePath: relPath)
            let entry = PathCFileUndoEntry(
                label: "移除任务：\(task.title)",
                scope: scope,
                mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: nil)]
            )
            await pathCUndo.record(entry)
            recordUndoSource(.pathC)
            _ = try await syncPathCRepository()
            return entry.toSummaryEntry(anchorID: anchorID)
        }
        await bindReindexHandlerForEditing()
        let entry = try await undoController.removeTaskLine(
            anchorID: anchorID, relativeFilePath: task.projectPath,
            scope: scope, label: "移除任务：\(task.title)"
        )
        recordUndoSource(.byte)
        return entry
    }

    @discardableResult
    func archiveTask(
        anchorID: AnchorID,
        archiveDirectory: String = "archive",
        referenceDate: Date = Date(),
        scope: String = "default"
    ) async throws -> (archiveRelativePath: String, entry: ByteUndoEntry) {
        guard let task = try await store.fetchTask(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        let monthKey = Self.archiveMonthKey(for: task, referenceDate: referenceDate)
        let rawDir = archiveDirectory.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let dir = rawDir.isEmpty ? "archive" : rawDir
        if try await fetchPathCTaskFilePath(anchorID: anchorID) != nil {
            let repo = TaskFileRepository(repoRoot: repoRootURL, archiveDir: dir)
            let scan = repo.scanRepository()
            let beforeMap = Dictionary(uniqueKeysWithValues: scan.taskFiles.compactMap { doc -> (String, Data)? in
                (try? Data(contentsOf: repoRootURL.appendingPathComponent(doc.filePath))).map { (doc.filePath, $0) }
            })
            let subtree = repo.collectSubtree(rootAnchorID: anchorID, from: scan.taskFiles)
            let archivedPaths = try repo.archiveTaskTree(rootAnchorID: anchorID, monthKey: monthKey, allTasks: scan.taskFiles)
            var mutations: [PathCFileMutation] = []
            for (src, dst) in zip(subtree, archivedPaths) {
                let dstAfter = try await pathCUndo.readBytes(relativePath: dst)
                mutations.append(PathCFileMutation(relativePath: src.filePath, beforeBytes: beforeMap[src.filePath], afterBytes: nil))
                mutations.append(PathCFileMutation(relativePath: dst, beforeBytes: nil, afterBytes: dstAfter))
            }
            let entry = PathCFileUndoEntry(label: "归档任务：\(task.title)", scope: scope, mutations: mutations)
            await pathCUndo.record(entry)
            recordUndoSource(.pathC)
            _ = try await syncPathCRepository()
            return (archivedPaths.first ?? "\(dir)/\(monthKey)", entry.toSummaryEntry(anchorID: anchorID))
        }
        let archiveRel = "\(dir)/\(monthKey).md"
        await bindReindexHandlerForEditing()
        let entry = try await undoController.removeTaskLine(
            anchorID: anchorID, relativeFilePath: task.projectPath,
            companionArchivePath: archiveRel, archiveMonthKey: monthKey,
            scope: scope, label: "归档任务：\(task.title)"
        )
        recordUndoSource(.byte)
        return (archiveRel, entry)
    }

    private func bindReindexHandlerForEditing() async {
        await undoController.setReindexHandler { [weak self] _, relativePath, data in
            guard let self else { return }
            try await self.reindexFile(relativePath: relativePath, content: data)
        }
    }

    private static func archiveMonthKey(for task: TaskNode, referenceDate: Date) -> String {
        if let done = task.meta.done, done.count >= 7 { return String(done.prefix(7)) }
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM"
        return fmt.string(from: referenceDate)
    }

    private static func describePatch(_ patch: TaskLinePatch) -> String {
        if patch.newTitle != nil { return "编辑标题" }
        if let status = patch.newStatus { return "状态 \(status.dslToken)" }
        if patch.clearPriority { return "清除优先级" }
        if let p = patch.newPriority { return "优先级 \(p.dslToken)" }
        if patch.clearDue { return "清除截止日期" }
        if patch.newDue != nil { return "修改截止日期" }
        return "编辑任务 \(patch.anchorID.markdownToken)"
    }
}
