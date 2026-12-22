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

    /// Builds a recursive project hierarchy combining Path C `_project.md` nodes and indexed tasks.
    func projectHierarchy(for tasks: [TaskNode]) -> [ProjectHierarchyNode] {
        let projects: [ProjectNode]
        if let space = activeSpace {
            let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
            projects = TaskFileRepository(repoRoot: repoURL).scanRepository().projects
        } else {
            projects = []
        }
        return ProjectHierarchyBuilder.build(from: projects, tasks: tasks)
    }

    /// Loads the raw Markdown body for a Path C single-task `.md` file; returns `nil` for legacy inline tasks.
    func loadPathCTaskBody(anchorID: AnchorID) -> String? {
        guard let space = activeSpace else { return nil }
        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        let repo = TaskFileRepository(repoRoot: repoURL)
        guard let doc = repo.scanRepository().taskFiles.first(where: { $0.anchorID == anchorID }) else {
            return nil
        }
        return doc.bodyMarkdown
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
