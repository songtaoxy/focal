import FocalCore
import Foundation

extension SpaceSession {
    static func isPathCTaskFile(_ relativePath: String) -> Bool {
        let name = (relativePath as NSString).lastPathComponent
        return TaskTreeKeys.extractAnchorID(fromFileName: name) != nil
    }

    static func isPathCProjectMeta(_ relativePath: String) -> Bool {
        ProjectNodeCodec.isProjectMetaFile((relativePath as NSString).lastPathComponent)
    }

    static func isPathCManagedMarkdown(_ relativePath: String) -> Bool {
        isPathCTaskFile(relativePath) || isPathCProjectMeta(relativePath)
    }

    @discardableResult
    public func syncPathCRepository() async throws -> Int {
        let scan = TaskFileRepository(repoRoot: repoRootURL).scanRepository()
        return try await store.syncPathCRepository(scan)
    }

    public func fetchProjectHierarchyData(
        includePrivate: Bool = true
    ) async throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        try await store.fetchProjectsWithCounts(includePrivate: includePrivate)
    }

    public func fetchPathCTaskBody(anchorID: AnchorID) async throws -> String? {
        try await store.fetchTaskBodyMarkdown(anchorID: anchorID)
    }

    public func fetchPathCTaskFilePath(anchorID: AnchorID) async throws -> String? {
        guard let rel = try await store.fetchTaskFilePath(anchorID: anchorID), !rel.isEmpty else {
            return nil
        }
        return rel
    }

    /// Creates a Path C project or subproject directory containing `_project.md` with undo support.
    @discardableResult
    public func createPathCProject(
        parentPath: String?,
        slug: String,
        title: String,
        icon: String? = nil,
        scope: String = "default"
    ) async throws -> ProjectNode {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw SpaceSessionError.emptyTaskTitle }
        let rawSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSlug = ProjectNode.normalizePath(rawSlug.isEmpty ? TaskTreeKeys.slugify(cleanTitle) : rawSlug)
            .replacingOccurrences(of: "/", with: "-")
        let finalSlug = normalizedSlug.isEmpty ? "project" : normalizedSlug
        let cleanParent = parentPath.map { ProjectNode.normalizePath($0) } ?? ""
        let targetPath: String
        if cleanParent.isEmpty {
            targetPath = "areas/\(finalSlug)"
        } else if cleanParent.hasPrefix("areas/") || cleanParent == "areas" {
            targetPath = "\(cleanParent)/\(finalSlug)"
        } else {
            targetPath = "areas/\(cleanParent)/\(finalSlug)"
        }
        let metaRelPath = "\(targetPath)/\(ProjectNodeCodec.metaFileName)"
        let validMetaPath = try AtomicFileWriter.validateRelativePath(metaRelPath)
        let metaURL = repoRootURL.appendingPathComponent(validMetaPath)
        let before = try await pathCUndo.readBytes(relativePath: validMetaPath)
        let projectID = CrockfordBase32Generator().generate().rawValue
        let node = ProjectNode(
            projectPath: targetPath,
            slug: finalSlug,
            title: cleanTitle,
            status: "active",
            orderKey: "a0",
            icon: icon?.isEmpty == true ? nil : icon,
            hasMetaFile: true,
            projectID: projectID
        )
        let data = ProjectNodeCodec.serialize(node)
        try FileManager.default.createDirectory(at: metaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AtomicFileWriter.write(data, to: metaURL)
        await pathCUndo.record(PathCFileUndoEntry(
            label: "新建项目：\(cleanTitle)",
            scope: scope,
            mutations: [PathCFileMutation(relativePath: validMetaPath, beforeBytes: before, afterBytes: data)]
        ))
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return node
    }

    @discardableResult
    public func savePathCTaskBody(
        anchorID: AnchorID,
        bodyMarkdown: String,
        scope: String = "default"
    ) async throws -> Bool {
        guard let relPath = try await fetchPathCTaskFilePath(anchorID: anchorID) else {
            return false
        }
        let before = try await pathCUndo.readBytes(relativePath: relPath)
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        _ = try repo.patchTask(relativePath: relPath, patch: TaskFilePatch(newBodyMarkdown: bodyMarkdown))
        let after = try await pathCUndo.readBytes(relativePath: relPath)
        await pathCUndo.record(PathCFileUndoEntry(
            label: "编辑正文",
            scope: scope,
            mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: after)]
        ))
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return true
    }

    @discardableResult
    public func moveTaskToProject(
        anchorID: AnchorID,
        projectPath: String,
        scope: String = "default"
    ) async throws -> [(from: String, to: String)] {
        let target = ProjectNode.normalizePath(projectPath)
        guard !target.isEmpty else { throw SpaceSessionError.invalidRelativePath(projectPath) }
        guard try await fetchPathCTaskFilePath(anchorID: anchorID) != nil else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        let scan = repo.scanRepository()
        let beforeMap = Dictionary(uniqueKeysWithValues: scan.taskFiles.compactMap { doc -> (String, Data)? in
            let url = repoRootURL.appendingPathComponent(doc.filePath)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (doc.filePath, data)
        })
        let moves = try repo.moveTaskTree(rootAnchorID: anchorID, toProjectPath: target, allTasks: scan.taskFiles)
        guard !moves.isEmpty else { return [] }
        var mutations: [PathCFileMutation] = []
        for move in moves {
            let srcBefore = beforeMap[move.from]
            let dstAfter = try await pathCUndo.readBytes(relativePath: move.to)
            mutations.append(PathCFileMutation(relativePath: move.from, beforeBytes: srcBefore, afterBytes: nil))
            mutations.append(PathCFileMutation(relativePath: move.to, beforeBytes: nil, afterBytes: dstAfter))
        }
        await pathCUndo.record(PathCFileUndoEntry(
            label: "移动任务至 \(target)",
            scope: scope,
            mutations: mutations
        ))
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return moves
    }

    @discardableResult
    public func reparentPathCTask(
        anchorID: AnchorID,
        newParent: AnchorID?,
        scope: String = "default"
    ) async throws -> ByteUndoEntry {
        guard let relPath = try await fetchPathCTaskFilePath(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        if newParent == anchorID {
            throw SpaceSessionError.invalidRelativePath(anchorID.rawValue)
        }
        let before = try await pathCUndo.readBytes(relativePath: relPath)
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        _ = try repo.reparentTask(relativePath: relPath, newParent: newParent)
        let after = try await pathCUndo.readBytes(relativePath: relPath)
        let label = newParent == nil ? "提升为顶级任务" : "修改父任务"
        let entry = PathCFileUndoEntry(
            label: label,
            scope: scope,
            mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: after)]
        )
        await pathCUndo.record(entry)
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return entry.toSummaryEntry(anchorID: anchorID)
    }

    /// Drains pending `_inbox_spool/` and `_ops_wal/` entries through `PathCReconciler` and refreshes the in-memory `SpaceTaskIndex`.
    @discardableResult
    public func reconcilePathCSyncBusIfNeeded() async throws -> PathCReconcileReport? {
        let rawSpool = try await syncTransport.pullPending()
        let freshSpool = rawSpool.filter { env in
            !consumedSpoolFingerprints.contains("\(env.anchorID.rawValue):\(env.hlcTimestamp)")
        }
        let wal = try await syncTransport.pullWalOperations()
        guard !freshSpool.isEmpty || !wal.isEmpty else { return nil }
        for env in freshSpool {
            consumedSpoolFingerprints.insert("\(env.anchorID.rawValue):\(env.hlcTimestamp)")
        }
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        let report = try PathCReconciler(repository: repo).reconcile(
            spoolEnvelopes: freshSpool,
            walOperations: wal,
            defaultMonthKey: Self.currentMonthKey()
        )
        let didMutate = !report.createdTaskPaths.isEmpty
            || !report.patchedTaskPaths.isEmpty
            || !report.movedTaskPaths.isEmpty
            || !report.archivedTaskPaths.isEmpty
        if didMutate {
            _ = try await syncPathCRepository()
        }
        return report
    }

    func togglePathCTaskStatusIfNeeded(
        anchorID: AnchorID,
        previousStatus: TaskStatus,
        newStatus: TaskStatus?,
        scope: String
    ) async throws -> ByteUndoEntry? {
        guard let relPath = try await fetchPathCTaskFilePath(anchorID: anchorID) else {
            return nil
        }
        let targetStatus = newStatus ?? Self.nextToggledStatus(from: previousStatus)
        let before = try await pathCUndo.readBytes(relativePath: relPath)
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        _ = try repo.patchTask(relativePath: relPath, patch: TaskFilePatch(newStatus: targetStatus))
        let after = try await pathCUndo.readBytes(relativePath: relPath)
        let entry = PathCFileUndoEntry(
            label: "Status \(targetStatus.dslToken)",
            scope: scope,
            mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: after)]
        )
        await pathCUndo.record(entry)
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return entry.toSummaryEntry(anchorID: anchorID)
    }

    func recordUndoSource(_ source: UndoSource) {
        undoSourceStack.append(source)
        redoSourceStack.removeAll()
    }

    private static func currentMonthKey() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: Date())
    }
}
