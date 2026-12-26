#if os(macOS)
import AppKit
import FocalCore
import SwiftUI

/// Thin `NSViewRepresentable` bridge connecting `AppCoordinator` to the virtualized AppKit SmartGrid.
struct SmartGridBridgeView: NSViewRepresentable {
    let tasks: [TaskNode]
    let snapshot: TaskGridSnapshot?
    let viewSpec: ViewSpec?
    let isSearchActive: Bool
    let highlightedAnchor: AnchorID?
    let columnRevision: Int
    let onToggleStatus: (AnchorID, TaskStatus) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    var editingActions = SmartGridEditingActions()

    init(
        tasks: [TaskNode],
        snapshot: TaskGridSnapshot?,
        viewSpec: ViewSpec?,
        isSearchActive: Bool,
        highlightedAnchor: AnchorID?,
        columnRevision: Int = 0,
        onToggleStatus: @escaping (AnchorID, TaskStatus) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        editingActions: SmartGridEditingActions = SmartGridEditingActions()
    ) {
        self.tasks = tasks
        self.snapshot = snapshot
        self.viewSpec = viewSpec
        self.isSearchActive = isSearchActive
        self.highlightedAnchor = highlightedAnchor
        self.columnRevision = columnRevision
        self.onToggleStatus = onToggleStatus
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.editingActions = editingActions
    }

    /// Convenience initializer wiring directly to `AppCoordinator` state and async commands.
    @MainActor
    init(coordinator: AppCoordinator) {
        let baseTasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        self.tasks = coordinator.filteredTasksBySelectedProject(baseTasks)
        self.snapshot = coordinator.snapshot
        self.viewSpec = coordinator.selectedViewSpec
        self.isSearchActive = coordinator.searchResults != nil
        self.highlightedAnchor = coordinator.highlightedTaskAnchor
        self.columnRevision = SmartGridColumnPreferences.shared.revision
        self.onToggleStatus = { anchorID, nextStatus in
            Task { await coordinator.toggleTaskStatus(anchorID: anchorID, to: nextStatus) }
        }
        self.onUndo = {
            Task { await coordinator.undo() }
        }
        self.onRedo = {
            Task { await coordinator.redo() }
        }
        self.editingActions = SmartGridEditingActions(
            onSelectTask: { anchorID in
                coordinator.handleTaskSelectionChange(anchorID)
            },
            onEditTask: { anchorID in
                coordinator.presentTaskEditor(for: anchorID)
            },
            onNewTask: {
                coordinator.presentCreateTask()
            },
            onCreateSubtask: { anchorID in
                coordinator.presentCreateSubtask(parentAnchorID: anchorID)
            },
            onMoveTaskToProject: { anchorID, projectPath in
                Task { _ = await coordinator.moveTaskToProject(anchorID: anchorID, projectPath: projectPath) }
            },
            onPromoteToTopLevel: { anchorID in
                Task { _ = await coordinator.reparentTask(anchorID: anchorID, newParent: nil) }
            },
            availableProjectPaths: {
                coordinator.flattenedProjectPaths()
            },
            onPatchTask: { patch in
                Task { _ = await coordinator.patchTask(patch) }
            },
            onCommitTitle: { anchorID, newTitle in
                let patch = TaskLinePatch(anchorID: anchorID, newTitle: newTitle)
                Task { _ = await coordinator.patchTask(patch, label: "行内重命名") }
            },
            onArchiveTask: { anchorID in
                Task { _ = await coordinator.archiveTask(anchorID: anchorID) }
            },
            onRemoveTask: { anchorID in
                Task { _ = await coordinator.removeTask(anchorID: anchorID) }
            }
        )
    }

    func makeCoordinator() -> SmartGridOutlineController {
        SmartGridOutlineController()
    }

    func makeNSView(context: Context) -> NSView {
        let controller = context.coordinator
        wireCallbacks(on: controller)
        controller.apply(
            tasks: tasks,
            snapshot: snapshot,
            viewSpec: viewSpec,
            isSearchActive: isSearchActive,
            highlightedAnchor: highlightedAnchor,
            columnRevision: columnRevision
        )
        return controller.containerView
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let controller = context.coordinator
        wireCallbacks(on: controller)
        controller.apply(
            tasks: tasks,
            snapshot: snapshot,
            viewSpec: viewSpec,
            isSearchActive: isSearchActive,
            highlightedAnchor: highlightedAnchor,
            columnRevision: columnRevision
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        let width = proposal.width ?? nsView.bounds.width
        let height = proposal.height ?? nsView.bounds.height
        return CGSize(width: max(0, width), height: max(0, height))
    }

    private func wireCallbacks(on controller: SmartGridOutlineController) {
        controller.onToggleStatus = onToggleStatus
        controller.onUndo = onUndo
        controller.onRedo = onRedo
        controller.editingActions = editingActions
    }
}
#endif
