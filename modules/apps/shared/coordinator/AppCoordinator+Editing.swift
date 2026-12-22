import Foundation
import FocalCore

/// Task creation, editing, inspector, and archive/removal commands for `AppCoordinator`.
extension AppCoordinator {
    /// Applies a targeted `TaskLinePatch` to the active session and refreshes visible views.
    @discardableResult
    public func patchTask(_ patch: TaskLinePatch, label: String? = nil) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            _ = try await session.patchTask(patch, label: label)
            await refreshAfterMutation()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Creates a new task inside the active space (default `inbox.md`) with undo support.
    @discardableResult
    public func createTask(_ draft: TaskCreateDraft) async -> AnchorID? {
        guard let session = activeSession else { return nil }
        do {
            let created = try await session.createTask(draft)
            highlightedTaskAnchor = created.anchorID
            await refreshAfterMutation()
            return created.anchorID
        } catch {
            presentError(error)
            return nil
        }
    }

    /// Safely removes a single task from its Markdown document with byte-level undo support.
    @discardableResult
    public func removeTask(anchorID: AnchorID) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            _ = try await session.removeTask(anchorID: anchorID)
            if editingTaskAnchor == anchorID {
                editingTaskAnchor = nil
            }
            if highlightedTaskAnchor == anchorID {
                highlightedTaskAnchor = nil
            }
            await refreshAfterMutation()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Safely archives a single task to `archive/YYYY-MM.md` with undo/redo support.
    @discardableResult
    public func archiveTask(
        anchorID: AnchorID,
        archiveDirectory: String = "archive"
    ) async -> String? {
        guard let session = activeSession else { return nil }
        do {
            let result = try await session.archiveTask(anchorID: anchorID, archiveDirectory: archiveDirectory)
            if editingTaskAnchor == anchorID {
                editingTaskAnchor = nil
            }
            if highlightedTaskAnchor == anchorID {
                highlightedTaskAnchor = nil
            }
            await refreshAfterMutation()
            return result.archiveRelativePath
        } catch {
            presentError(error)
            return nil
        }
    }

    /// Lists available Path C project directories (always including `inbox`) and any legacy `.md` files.
    public func availableMarkdownPaths() async -> [String] {
        guard let session = activeSession else { return ["inbox"] }
        return await session.indexedMarkdownPaths()
    }

    /// Opens the right-side inspector panel for the given task anchor.
    public func presentTaskEditor(for anchorID: AnchorID) {
        editingTaskAnchor = anchorID
        highlightedTaskAnchor = anchorID
    }

    /// Updates selection; keeps the inspector synced when already open.
    public func handleTaskSelectionChange(_ anchorID: AnchorID?) {
        highlightedTaskAnchor = anchorID
        if editingTaskAnchor != nil, let anchorID {
            editingTaskAnchor = anchorID
        }
    }

    /// Closes the right-side task editor inspector panel.
    public func dismissTaskEditor() {
        editingTaskAnchor = nil
    }

    /// Presents the new task creation form, defaulting to the currently selected project or `inbox`.
    public func presentCreateTask(inProject projectPath: String? = nil, parentAnchorID: AnchorID? = nil) {
        guard activeSpace != nil else { return }
        createTaskDefaultProjectPath = projectPath ?? selectedProjectPath ?? "inbox"
        createTaskDefaultParentAnchorID = parentAnchorID
        isCreateTaskPresented = true
    }

    /// Presents the new subtask creation sheet pre-filled with the parent task and its project directory.
    public func presentCreateSubtask(parentAnchorID: AnchorID) {
        let parentProject = taskNode(for: parentAnchorID).map {
            TaskFrontmatterCodec.inferProjectPath(fromFilePath: $0.projectPath)
        }
        let cleanParentProj = parentProject.flatMap { ProjectNode.normalizePath($0).isEmpty ? nil : $0 }
        presentCreateTask(inProject: cleanParentProj ?? selectedProjectPath ?? "inbox", parentAnchorID: parentAnchorID)
    }

    /// Dismisses the new task creation form.
    public func dismissCreateTask() {
        isCreateTaskPresented = false
        createTaskDefaultProjectPath = nil
        createTaskDefaultParentAnchorID = nil
    }

    /// Returns the currently visible `TaskNode` matching `anchorID`, if any.
    public func taskNode(for anchorID: AnchorID) -> TaskNode? {
        if let hit = searchResults?.first(where: { $0.anchorID == anchorID }) {
            return hit
        }
        return snapshot?.tasks.first(where: { $0.anchorID == anchorID })
    }

    func refreshAfterMutation() async {
        await refreshActiveView()
        if !activeSearchQuery.isEmpty {
            await searchFTS(query: activeSearchQuery)
        }
        await refreshUndoState()
    }
}
