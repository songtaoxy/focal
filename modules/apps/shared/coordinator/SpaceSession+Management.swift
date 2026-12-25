import FocalCore
import Foundation

extension SpaceSession {
    /// Patches YAML v2 management metadata fields on a Path C task file with byte-level undo.
    @discardableResult
    public func patchPathCTaskManagement(
        anchorID: AnchorID,
        patch: TaskManagementPatch,
        scope: String = "default"
    ) async throws -> ByteUndoEntry? {
        guard !patch.isEmpty else { return nil }
        guard let relPath = try await fetchPathCTaskFilePath(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        let before = try await pathCUndo.readBytes(relativePath: relPath)
        let repo = TaskFileRepository(repoRoot: repoRootURL)
        _ = try repo.patchTask(
            relativePath: relPath,
            patch: TaskFilePatch(managementPatch: patch)
        )
        let after = try await pathCUndo.readBytes(relativePath: relPath)
        guard after != before else { return nil }
        let entry = PathCFileUndoEntry(
            label: "更新管理字段",
            scope: scope,
            mutations: [PathCFileMutation(relativePath: relPath, beforeBytes: before, afterBytes: after)]
        )
        await pathCUndo.record(entry)
        recordUndoSource(.pathC)
        _ = try await syncPathCRepository()
        return entry.toSummaryEntry(anchorID: anchorID)
    }
}
