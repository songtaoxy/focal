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
    let onToggleStatus: (AnchorID, TaskStatus) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void

    init(
        tasks: [TaskNode],
        snapshot: TaskGridSnapshot?,
        viewSpec: ViewSpec?,
        isSearchActive: Bool,
        highlightedAnchor: AnchorID?,
        onToggleStatus: @escaping (AnchorID, TaskStatus) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void
    ) {
        self.tasks = tasks
        self.snapshot = snapshot
        self.viewSpec = viewSpec
        self.isSearchActive = isSearchActive
        self.highlightedAnchor = highlightedAnchor
        self.onToggleStatus = onToggleStatus
        self.onUndo = onUndo
        self.onRedo = onRedo
    }

    /// Convenience initializer wiring directly to `AppCoordinator` state and async commands.
    @MainActor
    init(coordinator: AppCoordinator) {
        self.tasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        self.snapshot = coordinator.snapshot
        self.viewSpec = coordinator.selectedViewSpec
        self.isSearchActive = coordinator.searchResults != nil
        self.highlightedAnchor = coordinator.highlightedTaskAnchor
        self.onToggleStatus = { anchorID, nextStatus in
            Task { await coordinator.toggleTaskStatus(anchorID: anchorID, to: nextStatus) }
        }
        self.onUndo = {
            Task { await coordinator.undo() }
        }
        self.onRedo = {
            Task { await coordinator.redo() }
        }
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
            highlightedAnchor: highlightedAnchor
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
            highlightedAnchor: highlightedAnchor
        )
    }

    private func wireCallbacks(on controller: SmartGridOutlineController) {
        controller.onToggleStatus = onToggleStatus
        controller.onUndo = onUndo
        controller.onRedo = onRedo
    }
}
#endif
