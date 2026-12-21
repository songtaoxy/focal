#if os(macOS)
import AppKit
import FocalCore

/// Zero-latency keyboard workflow handler for `NSOutlineView` navigation, status cycling, and undo/redo.
@MainActor
final class SmartGridKeyHandler {
    var onToggleStatus: ((AnchorID, TaskStatus) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?
    var onEditTask: ((AnchorID) -> Void)?
    var onInlineRename: ((AnchorID) -> Void)?
    var onNewTask: (() -> Void)?
    var onDeleteTask: ((AnchorID) -> Void)?

    /// Deterministic five-state lifecycle cycle defined by CHARTER.md §4.
    static func nextFiveState(from status: TaskStatus) -> TaskStatus {
        switch status {
        case .todo: return .doing
        case .doing: return .blocked
        case .blocked: return .done
        case .done: return .canceled
        case .canceled: return .todo
        }
    }

    /// Returns `true` when the key event is consumed and should not propagate or beep.
    func handle(event: NSEvent, in outlineView: NSOutlineView) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "z" {
            onUndo?()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            onRedo?()
            return true
        }

        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "n" {
            onNewTask?()
            return true
        }
        if flags == .command, event.keyCode == 51 { // Cmd + Delete
            return triggerSelectedTaskAction(in: outlineView, action: onDeleteTask)
        }
        if flags == .command, (event.keyCode == 36 || event.keyCode == 76) { // Cmd + Return
            return triggerSelectedTaskAction(in: outlineView, action: onEditTask)
        }

        guard flags.isEmpty else { return false }

        switch event.keyCode {
        case 120: // F2 inline rename
            return triggerSelectedTaskAction(in: outlineView, action: onInlineRename)
        case 125: // Down arrow
            moveSelection(delta: 1, in: outlineView)
            return true
        case 126: // Up arrow
            moveSelection(delta: -1, in: outlineView)
            return true
        case 124: // Right arrow
            expandSelection(in: outlineView)
            return true
        case 123: // Left arrow
            collapseOrSelectParent(in: outlineView)
            return true
        case 49: // Space
            return toggleSelectedTask(in: outlineView)
        case 36, 76: // Return / Numpad Enter
            return activateSelectedRow(in: outlineView)
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "j":
            moveSelection(delta: 1, in: outlineView)
            return true
        case "k":
            moveSelection(delta: -1, in: outlineView)
            return true
        case "l":
            expandSelection(in: outlineView)
            return true
        case "h":
            collapseOrSelectParent(in: outlineView)
            return true
        case "e":
            return triggerSelectedTaskAction(in: outlineView, action: onEditTask)
        default:
            return false
        }
    }

    private func triggerSelectedTaskAction(in outlineView: NSOutlineView, action: ((AnchorID) -> Void)?) -> Bool {
        let row = outlineView.selectedRow
        guard row >= 0, let taskItem = outlineView.item(atRow: row) as? SmartGridTaskItem else {
            return false
        }
        action?(taskItem.anchorID)
        return true
    }

    private func moveSelection(delta: Int, in outlineView: NSOutlineView) {
        let count = outlineView.numberOfRows
        guard count > 0 else { return }
        let current = outlineView.selectedRow
        let target: Int
        if current < 0 {
            target = delta >= 0 ? 0 : count - 1
        } else {
            target = max(0, min(count - 1, current + delta))
        }
        outlineView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        outlineView.scrollRowToVisible(target)
    }

    private func expandSelection(in outlineView: NSOutlineView) {
        let row = outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) else { return }
        if outlineView.isExpandable(item), !outlineView.isItemExpanded(item) {
            outlineView.expandItem(item)
        }
    }

    private func collapseOrSelectParent(in outlineView: NSOutlineView) {
        let row = outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) else { return }
        if outlineView.isExpandable(item), outlineView.isItemExpanded(item) {
            outlineView.collapseItem(item)
            return
        }
        if let parent = outlineView.parent(forItem: item) {
            let parentRow = outlineView.row(forItem: parent)
            if parentRow >= 0 {
                outlineView.selectRowIndexes(IndexSet(integer: parentRow), byExtendingSelection: false)
                outlineView.scrollRowToVisible(parentRow)
            }
        }
    }

    private func toggleSelectedTask(in outlineView: NSOutlineView) -> Bool {
        let row = outlineView.selectedRow
        guard row >= 0, let taskItem = outlineView.item(atRow: row) as? SmartGridTaskItem else {
            return false
        }
        onToggleStatus?(taskItem.anchorID, Self.nextFiveState(from: taskItem.task.status))
        return true
    }

    private func activateSelectedRow(in outlineView: NSOutlineView) -> Bool {
        let row = outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) else { return false }
        if let taskItem = item as? SmartGridTaskItem {
            onToggleStatus?(taskItem.anchorID, Self.nextFiveState(from: taskItem.task.status))
            return true
        }
        if outlineView.isExpandable(item) {
            if outlineView.isItemExpanded(item) {
                outlineView.collapseItem(item)
            } else {
                outlineView.expandItem(item)
            }
            return true
        }
        return false
    }
}
#endif
