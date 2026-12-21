import Foundation
import FocalCore

/// Input draft used to create a canonical Markdown task inside the active `SpaceSession`.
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

    public init(
        title: String,
        status: TaskStatus = .todo,
        priority: Priority? = nil,
        due: String? = nil,
        estimatedMinutes: Int? = nil,
        actualMinutes: Int? = nil,
        tags: [String] = [],
        customColumns: [String: String] = [:],
        relativeFilePath: String = "inbox.md"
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
    }
}

public extension SpaceSession {
    /// Looks up a single indexed task node by its stable `AnchorID`.
    func fetchTask(anchorID: AnchorID) async throws -> TaskNode? {
        try await store.fetchTask(anchorID: anchorID)
    }

    /// Returns the sorted list of relative markdown paths currently indexed in this session.
    func indexedMarkdownPaths() async -> [String] {
        let files = Self.collectMarkdownFiles(under: repoRootURL)
        var paths = Set(files.map(\.relativePath))
        paths.insert("inbox.md")
        return paths.sorted()
    }

    /// Atomically applies any `TaskLinePatch` through `ByteUndoController` and reindexes the file.
    @discardableResult
    func patchTask(
        _ patch: TaskLinePatch,
        scope: String = "default",
        label: String? = nil
    ) async throws -> ByteUndoEntry {
        guard let task = try await store.fetchTask(anchorID: patch.anchorID) else {
            throw SpaceSessionError.taskNotFound(patch.anchorID)
        }
        await bindReindexHandlerForEditing()
        let entryLabel = label ?? Self.describePatch(patch)
        return try await undoController.applyAndRecord(
            patches: [patch],
            relativeFilePath: task.projectPath,
            scope: scope,
            label: entryLabel
        )
    }

    /// Appends a new canonical task line (defaulting to `inbox.md`) with a generated `AnchorID`.
    @discardableResult
    func createTask(
        _ draft: TaskCreateDraft,
        scope: String = "default"
    ) async throws -> (anchorID: AnchorID, entry: ByteUndoEntry) {
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw SpaceSessionError.emptyTaskTitle
        }
        let rawPath = draft.relativeFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPath = rawPath.isEmpty ? "inbox.md" : rawPath
        let validatedPath: String
        do {
            validatedPath = try AtomicFileWriter.validateRelativePath(targetPath)
        } catch {
            throw SpaceSessionError.invalidRelativePath(targetPath)
        }
        guard validatedPath.lowercased().hasSuffix(".md") else {
            throw SpaceSessionError.invalidRelativePath(validatedPath)
        }
        await bindReindexHandlerForEditing()
        let anchorID = codec.generateAnchorID()
        let line = TaskDocumentMutator.formatTaskLine(
            status: draft.status,
            title: trimmedTitle,
            priority: draft.priority,
            due: draft.due,
            estimatedMinutes: draft.estimatedMinutes,
            actualMinutes: draft.actualMinutes,
            tags: draft.tags,
            customColumns: draft.customColumns,
            anchorID: anchorID
        )
        let entry = try await undoController.appendTaskLine(
            anchorID: anchorID,
            lineContent: line,
            relativeFilePath: validatedPath,
            scope: scope,
            label: "新建任务：\(trimmedTitle)"
        )
        return (anchorID, entry)
    }

    /// Safely removes a single task line from its source document with byte-level undo support.
    @discardableResult
    func removeTask(
        anchorID: AnchorID,
        scope: String = "default"
    ) async throws -> ByteUndoEntry {
        guard let task = try await store.fetchTask(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        await bindReindexHandlerForEditing()
        return try await undoController.removeTaskLine(
            anchorID: anchorID,
            relativeFilePath: task.projectPath,
            scope: scope,
            label: "移除任务：\(task.title)"
        )
    }

    /// Safely moves a single task line into `<archiveDirectory>/YYYY-MM.md` with undo/redo support.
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
        let archiveRel = "\(dir)/\(monthKey).md"
        await bindReindexHandlerForEditing()
        let entry = try await undoController.removeTaskLine(
            anchorID: anchorID,
            relativeFilePath: task.projectPath,
            companionArchivePath: archiveRel,
            archiveMonthKey: monthKey,
            scope: scope,
            label: "归档任务：\(task.title)"
        )
        return (archiveRel, entry)
    }

    private func bindReindexHandlerForEditing() async {
        await undoController.setReindexHandler { [weak self] _, relativePath, data in
            guard let self else { return }
            try await self.reindexFile(relativePath: relativePath, content: data)
        }
    }

    private static func archiveMonthKey(for task: TaskNode, referenceDate: Date) -> String {
        if let done = task.meta.done, done.count >= 7 {
            return String(done.prefix(7))
        }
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
