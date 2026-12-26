#if os(macOS)
import FocalCore
import Foundation

/// Applies inbox triage proposals across Path C directories using `TaskFileRepository`.
enum InboxTriagePathCApplier {
    /// Attempts to apply a single Path C proposal (patch + cross-directory move).
    /// Returns `true` when handled as a Path C file, or `false` to fall back to legacy line replacement.
    static func applyIfPathC(row: TriageProposalRow, repoURL: URL) throws -> Bool {
        guard let relPath = row.sourceRelativePath,
              let anchorRaw = row.proposal.anchorID,
              let anchorID = AnchorID(rawValue: anchorRaw) else {
            return false
        }
        let validPath = try GitProcessRunner.validateRelativePath(relPath)
        let candidateFile = repoURL.appendingPathComponent(validPath)
        let isTaskFile = TaskTreeKeys.extractAnchorID(fromFileName: candidateFile.lastPathComponent) != nil
        guard isTaskFile, FileManager.default.fileExists(atPath: candidateFile.path) else {
            return false
        }

        let repo = TaskFileRepository(repoRoot: repoURL)
        let priority = row.proposal.priority.flatMap { Priority(rawValue: $0.lowercased()) }
        let patch = TaskFilePatch(
            newSection: row.proposal.suggestedSection.isEmpty ? nil : row.proposal.suggestedSection,
            newPriority: priority,
            newTags: row.proposal.tags.isEmpty ? nil : row.proposal.tags
        )
        _ = try repo.patchTask(relativePath: validPath, patch: patch)
        var finalRelativePath = validPath

        if row.proposal.action == .move {
            let targetDir = resolveTargetDirectory(for: row.proposal)
            let currentDir = TaskFrontmatterCodec.inferProjectPath(fromFilePath: validPath)
            if !targetDir.isEmpty && targetDir != currentDir {
                let scan = repo.scanRepository()
                let moves = try repo.moveTaskTree(rootAnchorID: anchorID, toProjectPath: targetDir, allTasks: scan.taskFiles)
                if let movedPath = moves.first(where: { $0.from == validPath })?.to {
                    finalRelativePath = movedPath
                }
            }
        }

        let finalFileURL = repoURL.appendingPathComponent(finalRelativePath).standardizedFileURL
        let stdVaultURL = repoURL.standardizedFileURL
        Task { @MainActor in
            _ = try? await FocalMacVaultCaptureBridge.shared.ingestMarkdown(
                at: finalFileURL,
                vaultRootURL: stdVaultURL,
                note: "路径 C 分拣已同步至 focal.mtable"
            )
        }
        return true
    }

    static func resolveTargetDirectory(for proposal: InboxTriageProposal) -> String {
        let project = ProjectHierarchyBuilder.normalizeFolderPath(proposal.suggestedProject)
        let area = ProjectHierarchyBuilder.normalizeFolderPath(proposal.suggestedArea)
        if project.hasPrefix("areas/") || project == "inbox" {
            return project
        }
        if !area.isEmpty && !project.isEmpty {
            let cleanArea = area.hasPrefix("areas/") ? area : "areas/\(area)"
            return "\(cleanArea)/\(project)"
        }
        if !area.isEmpty {
            return area.hasPrefix("areas/") ? area : "areas/\(area)"
        }
        return project
    }
}
#endif
