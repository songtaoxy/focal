import FocalCore
import Foundation

extension SpaceSession {
    /// Returns `true` when `relativePath` matches a Path C single-task `<slug>--<id>.md` file.
    static func isPathCTaskFile(_ relativePath: String) -> Bool {
        let name = (relativePath as NSString).lastPathComponent
        return TaskTreeKeys.extractAnchorID(fromFileName: name) != nil
    }

    /// Returns `true` when `relativePath` points to a Path C `_project.md` metadata file.
    static func isPathCProjectMeta(_ relativePath: String) -> Bool {
        (relativePath as NSString).lastPathComponent == "_project.md"
    }

    /// Returns `true` when `relativePath` is managed by the Path C indexer rather than legacy inline parsing.
    static func isPathCManagedMarkdown(_ relativePath: String) -> Bool {
        isPathCTaskFile(relativePath) || isPathCProjectMeta(relativePath)
    }

    /// Scans `inbox/`, `areas/`, and `archive/YYYY-MM/` and incrementally synchronizes Path C rows into SQLite.
    @discardableResult
    public func syncPathCRepository() async throws -> Int {
        let scan = TaskFileRepository(repoRoot: repoRootURL).scanRepository()
        return try await store.syncPathCRepository(scan)
    }

    /// Queries all indexed projects and non-archived task counts from SQLite without touching disk.
    public func fetchProjectHierarchyData(
        includePrivate: Bool = true
    ) async throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        try await store.fetchProjectsWithCounts(includePrivate: includePrivate)
    }

    /// Reads the Markdown body for a Path C single-task file from SQLite without scanning the repository.
    public func fetchPathCTaskBody(anchorID: AnchorID) async throws -> String? {
        try await store.fetchTaskBodyMarkdown(anchorID: anchorID)
    }

    /// Drains pending `_inbox_spool/` and `_ops_wal/` entries through `PathCReconciler` and refreshes SQLite.
    @discardableResult
    public func reconcilePathCSyncBusIfNeeded() async throws -> PathCReconcileReport? {
        let spool = try await syncTransport.pullPending()
        let wal = try await syncTransport.pullWalOperations()
        guard !spool.isEmpty || !wal.isEmpty else { return nil }
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        let report = try PathCReconciler(repository: repo).reconcile(
            spoolEnvelopes: spool,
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
        guard let relPath = try await store.fetchTaskFilePath(anchorID: anchorID), !relPath.isEmpty else {
            return nil
        }
        let targetStatus = newStatus ?? Self.nextToggledStatus(from: previousStatus)
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        _ = try repo.patchTask(relativePath: relPath, patch: TaskFilePatch(newStatus: targetStatus))
        _ = try await syncPathCRepository()
        let patch = TaskLinePatch(anchorID: anchorID, newStatus: targetStatus)
        let inverse = TaskLinePatch(anchorID: anchorID, newStatus: previousStatus)
        return ByteUndoEntry(
            filePath: relPath,
            scope: scope,
            patches: [patch],
            inversePatches: [inverse],
            lineSlices: [],
            label: "Status \(targetStatus.dslToken)"
        )
    }

    private static func currentMonthKey() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: Date())
    }
}
