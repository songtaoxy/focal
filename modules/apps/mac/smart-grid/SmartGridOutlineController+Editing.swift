#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Container view notifying `SmartGridOutlineController` when AppKit finishes sizing the SwiftUI bridge.
@MainActor
final class SmartGridContainerView: NSView {
    var onLayout: (() -> Void)?
    private var lastReportedSize: NSSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateBackground()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, bounds.size != lastReportedSize else { return }
        lastReportedSize = bounds.size
        guard let onLayout else { return }
        // Defer viewport sync out of AppKit's layout pass to avoid layout/display re-entrancy.
        DispatchQueue.main.async { [weak self] in
            guard self != nil else { return }
            onLayout()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        layer?.backgroundColor = SmartGridPalette.cgColor(FocalColorPalette.tier0Surface, for: effectiveAppearance)
    }
}

/// Grouped editing callbacks keeping `SmartGridOutlineController` compact.
struct SmartGridEditingActions {
    var onSelectTask: ((AnchorID?) -> Void)?
    var onEditTask: ((AnchorID) -> Void)?
    var onNewTask: (() -> Void)?
    var onCreateSubtask: ((AnchorID) -> Void)?
    var onMoveTaskToProject: ((AnchorID, String) -> Void)?
    var onPromoteToTopLevel: ((AnchorID) -> Void)?
    var availableProjectPaths: (() -> [String])?
    var onPatchTask: ((TaskLinePatch) -> Void)?
    var onCommitTitle: ((AnchorID, String) -> Void)?
    var onArchiveTask: ((AnchorID) -> Void)?
    var onRemoveTask: ((AnchorID) -> Void)?
}

/// Context menu, double-click inspector launch, and inline title rename helpers for `SmartGridOutlineController`.
extension SmartGridOutlineController: NSMenuDelegate {
    var onEditTask: ((AnchorID) -> Void)? {
        get { editingActions.onEditTask }
        set { editingActions.onEditTask = newValue }
    }
    var onNewTask: (() -> Void)? {
        get { editingActions.onNewTask }
        set { editingActions.onNewTask = newValue }
    }
    var onPatchTask: ((TaskLinePatch) -> Void)? {
        get { editingActions.onPatchTask }
        set { editingActions.onPatchTask = newValue }
    }
    var onArchiveTask: ((AnchorID) -> Void)? {
        get { editingActions.onArchiveTask }
        set { editingActions.onArchiveTask = newValue }
    }
    var onRemoveTask: ((AnchorID) -> Void)? {
        get { editingActions.onRemoveTask }
        set { editingActions.onRemoveTask = newValue }
    }

    func configureEditingHooks() {
        outlineView.target = self
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.keyHandler?.onEditTask = { [weak self] anchor in self?.editingActions.onEditTask?(anchor) }
        outlineView.keyHandler?.onInlineRename = { [weak self] anchor in self?.beginInlineRename(anchorID: anchor) }
        outlineView.keyHandler?.onNewTask = { [weak self] in self?.editingActions.onNewTask?() }
        outlineView.keyHandler?.onDeleteTask = { [weak self] anchor in self?.editingActions.onRemoveTask?(anchor) }
        let menu = NSMenu(title: "任务操作")
        menu.delegate = self
        outlineView.menu = menu
    }

    func expandVisibleTree() {
        if dataSource.isGrouped {
            for group in dataSource.groups where !collapsedGroupIDs.contains(group.id) {
                outlineView.expandItem(group)
                for taskItem in group.tasks { expandTaskSubtree(taskItem) }
            }
        } else {
            for taskItem in dataSource.flatTasks { expandTaskSubtree(taskItem) }
        }
    }

    private func expandTaskSubtree(_ item: SmartGridTaskItem) {
        guard !item.children.isEmpty, !collapsedTaskAnchors.contains(item.anchorID) else { return }
        outlineView.expandItem(item)
        for child in item.children { expandTaskSubtree(child) }
    }

    func recordExpansionChange(_ notification: Notification, expanded: Bool) {
        if let group = notification.userInfo?["NSObject"] as? SmartGridGroupItem {
            if expanded { collapsedGroupIDs.remove(group.id) } else { collapsedGroupIDs.insert(group.id) }
        } else if let task = notification.userInfo?["NSObject"] as? SmartGridTaskItem {
            if expanded { collapsedTaskAnchors.remove(task.anchorID) } else { collapsedTaskAnchors.insert(task.anchorID) }
        }
    }

    func syncOutlineViewport() {
        let clipSize = scrollView.contentSize
        var geometryChanged = false
        if clipSize.width > 0 {
            let targetHeight = max(outlineView.frame.height, clipSize.height)
            if outlineView.frame.width < clipSize.width || outlineView.frame.height < clipSize.height {
                outlineView.setFrameSize(NSSize(width: max(outlineView.frame.width, clipSize.width), height: targetHeight))
                geometryChanged = true
            }
            outlineView.sizeLastColumnToFit()
        }
        if geometryChanged {
            outlineView.tile()
            outlineView.needsDisplay = true
        }
    }

    @objc func handleDoubleClick() {
        let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) else { return }
        if let taskItem = item as? SmartGridTaskItem {
            onEditTask?(taskItem.anchorID)
        } else if outlineView.isExpandable(item) {
            if outlineView.isItemExpanded(item) {
                outlineView.collapseItem(item)
            } else {
                outlineView.expandItem(item)
            }
        }
    }

    func beginInlineRename(anchorID: AnchorID) {
        let row = outlineView.selectedRow
        let targetRow: Int
        if row >= 0, let item = outlineView.item(atRow: row) as? SmartGridTaskItem, item.anchorID == anchorID {
            targetRow = row
        } else {
            guard let found = (0..<outlineView.numberOfRows).first(where: {
                (outlineView.item(atRow: $0) as? SmartGridTaskItem)?.anchorID == anchorID
            }) else { return }
            targetRow = found
        }
        let colIdx = outlineView.tableColumns.firstIndex(where: { $0.identifier.rawValue == "SmartGrid.col.title" }) ?? -1
        guard colIdx >= 0,
              let cell = outlineView.view(atColumn: colIdx, row: targetRow, makeIfNecessary: false) as? SmartGridTitleCellView else {
            onEditTask?(anchorID)
            return
        }
        cell.beginInlineRename()
    }
}
#endif
