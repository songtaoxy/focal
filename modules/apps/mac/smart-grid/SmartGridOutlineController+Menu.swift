#if os(macOS)
import AppKit
import FocalCore

extension SmartGridOutlineController {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === headerMenu {
            populateHeaderColumnMenu(menu)
            return
        }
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
        addItem(menu, title: "新建子任务…", action: #selector(menuCreateSubtask(_:)), rep: anchor)
        addItem(menu, title: "行内重命名", action: #selector(menuInlineRename(_:)), rep: anchor)
        if taskItem.task.parentAnchorID != nil {
            addItem(menu, title: "提升为顶级任务", action: #selector(menuPromoteTopLevel(_:)), rep: anchor)
        }
        let movePaths = editingActions.availableProjectPaths?() ?? ["inbox"]
        if !movePaths.isEmpty {
            let moveSub = NSMenu(title: "移动到项目")
            for path in movePaths {
                let item = NSMenuItem(title: path, action: #selector(menuMoveToProject(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = MenuMovePayload(anchorID: anchor, projectPath: path)
                moveSub.addItem(item)
            }
            let moveParent = NSMenuItem(title: "移动到项目", action: nil, keyEquivalent: "")
            moveParent.submenu = moveSub
            menu.addItem(moveParent)
        }
        menu.addItem(.separator())

        let statusSub = NSMenu(title: "切换状态")
        for status in TaskStatus.allCases {
            let item = NSMenuItem(title: Self.statusDisplayLabel(status), action: #selector(menuSetStatus(_:)), keyEquivalent: "")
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

    private func populateHeaderColumnMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let baseHeader = NSMenuItem(title: "基础列", action: nil, keyEquivalent: "")
        baseHeader.isEnabled = false
        menu.addItem(baseHeader)

        let baseKeys = SmartGridColumnPreferences.menuBaseColumnKeys(including: lastBaseColumns)
        for key in baseKeys {
            appendColumnToggleItem(to: menu, key: key)
        }

        menu.addItem(.separator())
        let mgmtHeader = NSMenuItem(title: "管理字段", action: nil, keyEquivalent: "")
        mgmtHeader.isEnabled = false
        menu.addItem(mgmtHeader)

        for key in SmartGridColumnRegistry.managementColumnKeys {
            appendColumnToggleItem(to: menu, key: key)
        }

        menu.addItem(.separator())
        let resetItem = NSMenuItem(title: "恢复视图默认列", action: #selector(menuResetColumns), keyEquivalent: "")
        resetItem.target = self
        resetItem.isEnabled = columnPreferences.hasCustomColumns(for: lastViewID)
        menu.addItem(resetItem)
    }

    private func appendColumnToggleItem(to menu: NSMenu, key: String) {
        let item = NSMenuItem(
            title: SmartGridColumnRegistry.columnTitle(for: key),
            action: #selector(menuToggleColumn(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = key
        let isVisible = columnPreferences.isColumnVisible(key, viewID: lastViewID, baseColumns: lastBaseColumns)
        item.state = isVisible ? .on : .off
        item.isEnabled = !SmartGridColumnPreferences.lockedColumnKeys.contains(key.lowercased())
        menu.addItem(item)
    }

    @objc private func menuToggleColumn(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        columnPreferences.toggleColumn(key, viewID: lastViewID, baseColumns: lastBaseColumns)
        refreshColumnsFromPreferences()
    }

    @objc private func menuResetColumns() {
        columnPreferences.resetToDefault(viewID: lastViewID)
        refreshColumnsFromPreferences()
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
    @objc private func menuCreateSubtask(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { editingActions.onCreateSubtask?(anchor) }
    }
    @objc private func menuPromoteTopLevel(_ sender: NSMenuItem) {
        if let anchor = sender.representedObject as? AnchorID { editingActions.onPromoteToTopLevel?(anchor) }
    }
    @objc private func menuMoveToProject(_ sender: NSMenuItem) {
        if let p = sender.representedObject as? MenuMovePayload {
            editingActions.onMoveTaskToProject?(p.anchorID, p.projectPath)
        }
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
        onPatchTask?(TaskLinePatch(anchorID: p.anchorID, newPriority: p.priority, clearPriority: p.priority == nil))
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

private final class MenuMovePayload: NSObject {
    let anchorID: AnchorID
    let projectPath: String
    init(anchorID: AnchorID, projectPath: String) {
        self.anchorID = anchorID
        self.projectPath = projectPath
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
