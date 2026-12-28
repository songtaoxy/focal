import FocalCore
import Foundation

public extension AppCoordinator {
    /// Selects a mutually exclusive project folder (`nil` switches to the `all-tasks` view).
    func selectProject(path: String?) {
        let normalized = path.map { ProjectHierarchyBuilder.normalizeFolderPath($0) }
        let cleanPath = (normalized?.isEmpty == true) ? nil : normalized
        isAnalyticsSelected = false
        activeAnalyticsFilter = nil
        isClipVaultSelected = false
        if let cleanPath {
            selectedViewSpec = nil
            selectedProjectPath = cleanPath
        } else {
            selectedProjectPath = nil
            selectedViewSpec = viewPresets.first(where: { $0.id == ViewSpec.defaultAllTasks.id }) ?? .defaultAllTasks
        }
        Task { await refreshActiveView() }
    }

    /// Display title for the currently selected project directory, if any.
    var selectedProjectTitle: String? {
        guard let selectedProjectPath, !selectedProjectPath.isEmpty else { return nil }
        if let node = Self.findProjectNode(path: selectedProjectPath, in: cachedProjectHierarchy) {
            return node.title
        }
        return selectedProjectPath.split(separator: "/").last.map(String.init) ?? selectedProjectPath
    }

    private static func findProjectNode(path: String, in nodes: [ProjectHierarchyNode]) -> ProjectHierarchyNode? {
        for node in nodes {
            if node.projectPath == path { return node }
            if let children = node.children, let match = findProjectNode(path: path, in: children) {
                return match
            }
        }
        return nil
    }

    /// Filters a task list by `selectedProjectPath`, matching descendants recursively.
    func filteredTasksBySelectedProject(_ tasks: [TaskNode]) -> [TaskNode] {
        guard let selectedProjectPath, !selectedProjectPath.isEmpty else { return tasks }
        return tasks.filter { ProjectHierarchyBuilder.isTask($0, inProjectPath: selectedProjectPath) }
    }

    /// Refreshes the cached workspace-wide project hierarchy asynchronously from SQLite.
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

    /// Flattened list of project directory paths (always starting with `inbox`) for pickers and menus.
    func flattenedProjectPaths() -> [String] {
        var paths: [String] = ["inbox"]
        func walk(_ nodes: [ProjectHierarchyNode]) {
            for node in nodes {
                let norm = ProjectNode.normalizePath(node.projectPath)
                if !norm.isEmpty && !paths.contains(norm) {
                    paths.append(norm)
                }
                if let children = node.children { walk(children) }
            }
        }
        walk(cachedProjectHierarchy)
        return paths
    }

    /// Opens the modal creation dialog for a top-level or nested Path C project (`_project.md`).
    func presentCreateProject(parentPath: String?) {
        guard activeSpace != nil else { return }
        createProjectParentPath = parentPath.map { ProjectNode.normalizePath($0) }
        isCreateProjectPresented = true
    }

    func dismissCreateProject() {
        isCreateProjectPresented = false
        createProjectParentPath = nil
    }

    /// Creates a Path C project or subproject directory (`_project.md`), refreshes tree, and selects it.
    @discardableResult
    func createProject(parentPath: String?, slug: String, title: String, icon: String? = nil) async -> ProjectNode? {
        guard let session = activeSession else { return nil }
        do {
            let node = try await session.createPathCProject(
                parentPath: parentPath,
                slug: slug,
                title: title,
                icon: icon
            )
            await refreshAfterMutation()
            isAnalyticsSelected = false
            isClipVaultSelected = false
            selectedViewSpec = nil
            selectedProjectPath = node.projectPath
            await refreshActiveView()
            return node
        } catch {
            presentError(error)
            return nil
        }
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

    /// Losslessly updates the Markdown body of a Path C single-task `.md` file via `SpaceSession`.
    func savePathCTaskBody(anchorID: AnchorID, bodyMarkdown: String) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            let ok = try await session.savePathCTaskBody(anchorID: anchorID, bodyMarkdown: bodyMarkdown)
            if ok { await refreshAfterMutation() }
            return ok
        } catch {
            presentError(error)
            return false
        }
    }

    /// Moves a Path C task subtree to a target directory (e.g. `areas/work/focal`) with file-level undo.
    @discardableResult
    func moveTaskToProject(anchorID: AnchorID, projectPath: String) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            _ = try await session.moveTaskToProject(anchorID: anchorID, projectPath: projectPath)
            await refreshAfterMutation()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Changes a Path C task's `parent` field (or promotes it to top-level when `newParent == nil`).
    @discardableResult
    func reparentTask(anchorID: AnchorID, newParent: AnchorID?) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            _ = try await session.reparentPathCTask(anchorID: anchorID, newParent: newParent)
            await refreshAfterMutation()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Patches YAML v2 management metadata fields on a Path C task file with file-level undo.
    @discardableResult
    func updateTaskManagement(anchorID: AnchorID, patch: TaskManagementPatch) async -> Bool {
        guard let session = activeSession, !patch.isEmpty else { return false }
        do {
            let entry = try await session.patchPathCTaskManagement(anchorID: anchorID, patch: patch)
            if entry != nil {
                await refreshAfterMutation()
            }
            return entry != nil
        } catch {
            presentError(error)
            return false
        }
    }
}
