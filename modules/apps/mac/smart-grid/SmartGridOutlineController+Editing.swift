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
        onLayout?()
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
        let clipWidth = scrollView.contentSize.width
        if clipWidth > 0 {
            if outlineView.frame.width < clipWidth {
                outlineView.setFrameSize(NSSize(width: clipWidth, height: max(outlineView.frame.height, scrollView.contentSize.height)))
            }
            outlineView.sizeLastColumnToFit()
        }
        outlineView.tile()
        outlineView.needsDisplay = true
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clickedRow = outlineView.clickedRow
        guard clickedRow >= 0, let taskItem = outlineView.item(atRow: clickedRow) as? SmartGridTaskItem else {
            let newItem = NSMenuItem(title: "新建任务…", action: #selector(menuNewTask), keyEquivalent: "n")
            newItem.target = self
            menu.addItem(newItem)
            return
        }
        outlineView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
        let anchor = taskItem.anchorID

        addItem(menu, title: "编辑详情…", action: #selector(menuEditTask(_:)), rep: anchor)
        addItem(menu, title: "行内重命名", action: #selector(menuInlineRename(_:)), rep: anchor)
        menu.addItem(.separator())

        let statusSub = NSMenu(title: "切换状态")
        for status in TaskStatus.allCases {
            let label = Self.statusDisplayLabel(status)
            let item = NSMenuItem(title: label, action: #selector(menuSetStatus(_:)), keyEquivalent: "")
            item.target = self
            item.state = taskItem.task.status == status ? .on : .off
            item.representedObject = MenuStatusPayload(anchorID: anchor, status: status)
            statusSub.addItem(item)
        }
        let statusParent = NSMenuItem(title: "切换状态", action: nil, keyEquivalent: "")
        statusParent.submenu = statusSub
        menu.addItem(statusParent)

        let prioritySub = NSMenu(title: "设置优先级")
        let clearP = NSMenuItem(title: "无优先级", action: #selector(menuSetPriority(_:)), keyEquivalent: "")
        clearP.target = self
        clearP.state = taskItem.task.meta.priority == nil ? .on : .off
        clearP.representedObject = MenuPriorityPayload(anchorID: anchor, priority: nil)
        prioritySub.addItem(clearP)
        for p in Priority.allCases {
            let item = NSMenuItem(title: p.dslToken, action: #selector(menuSetPriority(_:)), keyEquivalent: "")
            item.target = self
            item.state = taskItem.task.meta.priority == p ? .on : .off
            item.representedObject = MenuPriorityPayload(anchorID: anchor, priority: p)
            prioritySub.addItem(item)
        }
        let priorityParent = NSMenuItem(title: "设置优先级", action: nil, keyEquivalent: "")
        priorityParent.submenu = prioritySub
        menu.addItem(priorityParent)

        menu.addItem(.separator())
        addItem(menu, title: "归档任务", action: #selector(menuArchiveTask(_:)), rep: anchor)
        addItem(menu, title: "移除任务", action: #selector(menuRemoveTask(_:)), rep: anchor)
        menu.addItem(.separator())

        let undoItem = NSMenuItem(title: "撤销", action: #selector(menuUndo), keyEquivalent: "z")
        undoItem.target = self
        menu.addItem(undoItem)
        let redoItem = NSMenuItem(title: "重做", action: #selector(menuRedo), keyEquivalent: "Z")
        redoItem.target = self
        menu.addItem(redoItem)
    }

    private func addItem(_ menu: NSMenu, title: String, action: Selector, rep: Any) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = rep
        menu.addItem(item)
    }

    @objc private func menuNewTask() { onNewTask?() }
    @objc private func menuUndo() { onUndo?() }
    @objc private func menuRedo() { onRedo?() }
    @objc private func menuEditTask(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { onEditTask?(anchor) }
    }
    @objc private func menuInlineRename(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { beginInlineRename(anchorID: anchor) }
    }
    @objc private func menuArchiveTask(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { onArchiveTask?(anchor) }
    }
    @objc private func menuRemoveTask(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { onRemoveTask?(anchor) }
    }
    @objc private func menuSetStatus(_ sender: NSMenuItem) {
        if let p = sender.representedObject as? MenuStatusPayload { onToggleStatus?(p.anchorID, p.status) }
    }
    @objc private func menuSetPriority(_ sender: NSMenuItem) {
        guard let p = sender.representedObject as? MenuPriorityPayload else { return }
        let patch = TaskLinePatch(
            anchorID: p.anchorID,
            newPriority: p.priority,
            clearPriority: p.priority == nil
        )
        onPatchTask?(patch)
    }

    static func statusDisplayLabel(_ status: TaskStatus) -> String {
        switch status {
        case .todo: return "待办 [ ]"
        case .doing: return "进行中 [-]"
        case .blocked: return "阻塞 [!]"
        case .done: return "已完成 [x]"
        case .canceled: return "已取消 [~]"
        }
    }
}

private final class MenuStatusPayload: NSObject {
    let anchorID: AnchorID
    let status: TaskStatus
    init(anchorID: AnchorID, status: TaskStatus) {
        self.anchorID = anchorID
        self.status = status
    }
}

private final class MenuPriorityPayload: NSObject {
    let anchorID: AnchorID
    let priority: Priority?
    init(anchorID: AnchorID, priority: Priority?) {
        self.anchorID = anchorID
        self.priority = priority
    }
}
#endif
