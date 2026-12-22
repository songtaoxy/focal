import FocalCore
import Foundation

public extension AppCoordinator {
    /// Selects a hierarchical project folder filter (`nil` clears the filter).
    func selectProject(path: String?) {
        let normalized = path.map { ProjectHierarchyBuilder.normalizeFolderPath($0) }
        selectedProjectPath = (normalized?.isEmpty == true) ? nil : normalized
    }

    /// Filters a task list by `selectedProjectPath`, matching descendants recursively.
    func filteredTasksBySelectedProject(_ tasks: [TaskNode]) -> [TaskNode] {
        guard let selectedProjectPath, !selectedProjectPath.isEmpty else { return tasks }
        return tasks.filter { ProjectHierarchyBuilder.isTask($0, inProjectPath: selectedProjectPath) }
    }

    /// Refreshes the cached workspace-wide project hierarchy asynchronously from SQLite (zero main-thread disk scan).
    func refreshProjectHierarchy() async {
        guard let session = activeSession else {
            cachedProjectHierarchy = []
            return
        }
        do {
            let data = try await session.fetchProjectHierarchyData(includePrivate: includePrivate)
            cachedProjectHierarchy = ProjectHierarchyBuilder.build(from: data.projects, taskCounts: data.taskCounts)
        } catch {
            presentError(error)
        }
    }

    /// Returns the asynchronously cached workspace-wide project hierarchy without scanning disk on `@MainActor`.
    func projectHierarchy(for tasks: [TaskNode]) -> [ProjectHierarchyNode] {
        _ = tasks
        return cachedProjectHierarchy
    }

    /// Loads the indexed Markdown body for a Path C single-task `.md` file asynchronously from SQLite.
    func loadPathCTaskBody(anchorID: AnchorID) async -> String? {
        guard let session = activeSession else { return nil }
        do {
            return try await session.fetchPathCTaskBody(anchorID: anchorID)
        } catch {
            presentError(error)
            return nil
        }
    }

    /// Losslessly updates the Markdown body of a Path C single-task `.md` file and triggers reindex.
    func savePathCTaskBody(anchorID: AnchorID, bodyMarkdown: String) async -> Bool {
        guard let space = activeSpace else { return false }
        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        let repo = TaskFileRepository(repoRoot: repoURL)
        guard let doc = repo.scanRepository().taskFiles.first(where: { $0.anchorID == anchorID }) else {
            return false
        }
        do {
            _ = try repo.patchTask(relativePath: doc.filePath, patch: TaskFilePatch(newBodyMarkdown: bodyMarkdown))
            await reindexAll()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Moves a Path C task subtree to a target directory (e.g. `areas/work/focal`) and reindexes.
    func moveTaskToProject(anchorID: AnchorID, projectPath: String) async -> Bool {
        guard let space = activeSpace else { return false }
        let target = ProjectHierarchyBuilder.normalizeFolderPath(projectPath)
        guard !target.isEmpty else { return false }
        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        let repo = TaskFileRepository(repoRoot: repoURL)
        let scan = repo.scanRepository()
        do {
            _ = try repo.moveTaskTree(rootAnchorID: anchorID, toProjectPath: target, allTasks: scan.taskFiles)
            await reindexAll()
            return true
        } catch {
            presentError(error)
            return false
        }
    }
}
