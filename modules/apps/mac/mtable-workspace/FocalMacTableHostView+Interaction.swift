#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface

extension FocalMacTableHostView.Coordinator {
    func handleMouseDown(_ event: NSEvent) {
        let pt = surfaceView.convert(event.locationInWindow, from: nil)
        surfaceView.window?.makeFirstResponder(surfaceView)
        commitAndEndInlineEdit(save: true)
        dismissActiveFieldPopover()
        guard let coord = geometry.hitTest(viewportX: pt.x, viewportY: pt.y, scrollX: scrollX, scrollY: scrollY) else {
            selection = nil
            controller.clearSelection()
            pushSnapshotAndRender()
            return
        }
        if coord.row == 0 {
            _ = beginHeaderDragOrSort(coord: coord, event: event)
            return
        }
        if let info = groupHeaderInfo(atDisplayRow: coord.row) { handleSyntheticRowClick(info); return }
        guard let rowID = snapshot.rowID(at: coord.row - 1),
              coord.column < snapshot.schema.columns.count else {
            selection = nil
            controller.clearSelection()
            pushSnapshotAndRender()
            return
        }
        let column = snapshot.schema.columns[coord.column]
        let cellFrame = screenCellFrame(for: coord)
        if sheetTab == .tasks, surfaceView.hitTestHierarchyDisclosure(at: pt, row: coord.row - 1, column: coord.column, cellFrame: cellFrame) != nil {
            controller.toggleCollapse(rowID: rowID)
            return
        }
        if sheetTab == .tasks {
            if applyClickSelection(event: event, coord: coord, rowID: rowID, columnID: column.id) { return }
        } else {
            selectCell(coord: coord, rowID: rowID, columnID: column.id)
        }

        if sheetTab == .tasks, column.id == FocalMTableColumns.status, event.clickCount == 1 {
            Task { [weak self] in await self?.controller.toggleRowDone(rowID: rowID) }
            return
        }
        if sheetTab == .tasks, column.id == FocalMTableColumns.isPrivate, event.clickCount == 1 {
            let next = controller.rawValue(rowID: rowID, columnID: column.id) == "true" ? "false" : "true"
            Task { [weak self] in await self?.controller.setCellValue(rowID: rowID, columnID: column.id, value: next) }
            return
        }
        if event.clickCount >= 2 {
            beginEdit(coord: coord, rowID: rowID, column: column, screenFrame: cellFrame)
        }
    }

    func handleRightClick(_ event: NSEvent) {
        dismissActiveFieldPopover()
        let pt = surfaceView.convert(event.locationInWindow, from: nil)
        guard let coord = geometry.hitTest(viewportX: pt.x, viewportY: pt.y, scrollX: scrollX, scrollY: scrollY),
              coord.column < snapshot.schema.columns.count else { return }
        if coord.row == 0 {
            presentColumnHeaderConfigPopover(column: snapshot.schema.columns[coord.column], screenFrame: screenCellFrame(for: coord))
            return
        }
        if isSyntheticDataRow(coord.row - 1) { return }
        guard let rowID = snapshot.rowID(at: coord.row - 1) else { return }
        let column = snapshot.schema.columns[coord.column]
        if sheetTab == .contacts {
            selectCell(coord: coord, rowID: rowID, columnID: column.id)
            presentContactsContextMenu(event: event, rowID: rowID, column: column)
            return
        }
        if controller.selectedRowIDs.count > 1 && controller.selectedRowIDs.contains(rowID) {
            presentBatchContextMenu(event: event)
            return
        }
        selection = RectangularSelection(single: coord)
        controller.selectSingleRow(rowID, columnID: column.id)
        pushSnapshotAndRender()
        let menu = NSMenu(title: "任务操作")
        appendJumpToContactItems(to: menu, rowID: rowID, column: column)
        let isDone = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.status) == "done"
        let toggleItem = menu.addItem(
            withTitle: isDone ? "重新打开 (todo)" : "标记完成 (progress=100%)",
            action: #selector(contextToggleDone(_:)),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.representedObject = rowID.rawValue
        if controller.hasChildren(rowID) {
            let label = controller.collapsedRowIDs.contains(rowID) ? "展开子任务" : "折叠子任务"
            let foldItem = menu.addItem(withTitle: label, action: #selector(contextToggleFold(_:)), keyEquivalent: "")
            foldItem.target = self
            foldItem.representedObject = rowID.rawValue
        }
        menu.addItem(.separator())
        let setParentItem = menu.addItem(withTitle: "设父任务…", action: #selector(contextSetParent(_:)), keyEquivalent: "")
        setParentItem.target = self
        setParentItem.representedObject = [rowID.rawValue, String(coord.row), String(coord.column)]
        let currentParent = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.parentID).trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentParent.isEmpty {
            let rootItem = menu.addItem(withTitle: "移至顶层", action: #selector(contextMoveToRoot(_:)), keyEquivalent: "")
            rootItem.target = self
            rootItem.representedObject = rowID.rawValue
        }
        let addChildItem = menu.addItem(withTitle: "新增子任务", action: #selector(contextAddChildTask(_:)), keyEquivalent: "")
        addChildItem.target = self
        addChildItem.representedObject = rowID.rawValue
        if column.typeID == .singleSelect, !column.options.isEmpty {
            let sub = NSMenu(title: column.name)
            for opt in column.options {
                let optItem = sub.addItem(withTitle: opt.label, action: #selector(contextSetOption(_:)), keyEquivalent: "")
                optItem.target = self
                optItem.representedObject = [rowID.rawValue, column.id.rawValue, opt.label]
            }
            let parent = NSMenuItem(title: "设置「\(column.name)」", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        }
        menu.addItem(.separator())
        let selectAllItem = menu.addItem(withTitle: "全选可见任务以批量操作（⌘A）", action: #selector(contextSelectAllForBatch(_:)), keyEquivalent: "")
        selectAllItem.target = self
        let delItem = menu.addItem(withTitle: "删除任务…", action: #selector(contextDeleteSingleRow(_:)), keyEquivalent: "")
        delItem.target = self
        delItem.representedObject = rowID.rawValue
        NSMenu.popUpContextMenu(menu, with: event, for: surfaceView)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        if sheetTab == .contacts, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "[", controller.currentReturnTarget != nil {
            controller.returnToSourceTask()
            return true
        }
        if sheetTab == .tasks, handleMultiSelectKeyDown(event) { return true }
        guard editingTarget == nil, let current = selection?.anchor else { return false }
        let maxCol = max(0, snapshot.schema.columns.count - 1)
        switch event.keyCode {
        case 126: if let next = FocalMacGroupRowSupport.adjacentDataDisplayRow(from: current.row, step: -1, snapshot: snapshot, groupHeaders: groupHeadersByRowIndex, usesSyntheticHeader: true) { moveSelection(to: CellCoordinate(row: next, column: current.column)) }; return true
        case 125: if let next = FocalMacGroupRowSupport.adjacentDataDisplayRow(from: current.row, step: 1, snapshot: snapshot, groupHeaders: groupHeadersByRowIndex, usesSyntheticHeader: true) { moveSelection(to: CellCoordinate(row: next, column: current.column)) }; return true
        case 123: moveSelection(to: CellCoordinate(row: current.row, column: max(0, current.column - 1))); return true
        case 124: moveSelection(to: CellCoordinate(row: current.row, column: min(maxCol, current.column + 1))); return true
        case 36:
            guard current.row >= 1, !isSyntheticDataRow(current.row - 1), let rowID = snapshot.rowID(at: current.row - 1), current.column < snapshot.schema.columns.count else { return false }
            beginEdit(coord: current, rowID: rowID, column: snapshot.schema.columns[current.column], screenFrame: screenCellFrame(for: current))
            return true
        case 49:
            guard sheetTab == .tasks, current.row >= 1, !isSyntheticDataRow(current.row - 1), let rowID = snapshot.rowID(at: current.row - 1) else { return false }
            Task { [weak self] in await self?.controller.toggleRowDone(rowID: rowID) }
            return true
        default: return false
        }
    }

    func beginEdit(coord: CellCoordinate, rowID: RowID, column: ColumnDefinition, screenFrame: CGRect) {
        guard !column.isReadOnly, !isSyntheticDataRow(coord.row - 1) else { return }
        if presentFieldPopoverIfNeeded(coord: coord, rowID: rowID, column: column, screenFrame: screenFrame) {
            return
        }
        let initial = cellRawValue(rowID: rowID, columnID: column.id)
        editingTarget = (rowID, column.id)
        let rect = GridRect(x: screenFrame.minX, y: screenFrame.minY, width: max(80, screenFrame.width), height: max(24, screenFrame.height))
        editorHost.beginTextEdit(at: coord, cellRect: rect, initialText: initial, palette: surfaceView.palette)
        _ = editorHost.mountEditor(in: surfaceView) { [weak self] selector, text in
            guard let self else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.insertTab(_:)) {
                self.commitInlineEdit(text: text)
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                self.editingTarget = nil
                self.editorHost.endActiveEdit()
                return true
            }
            return false
        }
    }

    func commitAndEndInlineEdit(save: Bool) {
        guard editingTarget != nil else { return }
        if save, let text = editorHost.currentEditorText { commitInlineEdit(text: text) }
        else { editingTarget = nil; editorHost.endActiveEdit() }
    }

    func commitInlineEdit(text: String) {
        guard let target = editingTarget else { return }
        editingTarget = nil
        editorHost.endActiveEdit()
        let trimmed = text.trimmingCharacters(in: .newlines)
        Task { [weak self] in
            await self?.writeCellValue(rowID: target.rowID, columnID: target.columnID, value: trimmed.isEmpty ? nil : trimmed)
        }
    }

    @objc func contextToggleDone(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        Task { [weak self] in await self?.controller.toggleRowDone(rowID: RowID(raw)) }
    }

    @objc func contextToggleFold(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        controller.toggleCollapse(rowID: RowID(raw))
    }

    @objc func contextSetOption(_ sender: NSMenuItem) {
        guard let args = sender.representedObject as? [String], args.count == 3 else { return }
        Task { [weak self] in await self?.writeCellValue(rowID: RowID(args[0]), columnID: ColumnID(args[1]), value: args[2]) }
    }

    @objc func contextSetParent(_ sender: NSMenuItem) {
        guard let args = sender.representedObject as? [String], args.count == 3,
              let row = Int(args[1]), let col = Int(args[2]) else { return }
        let frame = screenCellFrame(for: CellCoordinate(row: row, column: col))
        presentParentPickerPopover(rowID: RowID(args[0]), screenFrame: frame)
    }

    @objc func contextMoveToRoot(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.controller.setCellValue(rowID: RowID(raw), columnID: FocalMTableColumns.parentID, value: nil)
            self.controller.lastSyncNote = "已移至顶层"
        }
    }

    @objc func contextAddChildTask(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let parentRowID = RowID(raw)
        let alert = NSAlert()
        alert.messageText = "新增子任务"
        let parentTitle = controller.rawValue(rowID: parentRowID, columnID: FocalMTableColumns.title)
        alert.informativeText = parentTitle.isEmpty ? "将自动关联当前任务为父任务。" : "将自动归属到「\(parentTitle)」。"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "输入子任务标题"
        alert.accessoryView = input
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let uid = controller.rawValue(rowID: parentRowID, columnID: FocalMTableColumns.uid).trimmingCharacters(in: .whitespacesAndNewlines)
        let parentToken = uid.isEmpty ? parentRowID.rawValue : uid
        Task { [weak self] in
            guard let self, let coord = self.controller.syncCoordinator else { return }
            do {
                let childID = try await coord.insertLightweightTodo(title: title, extraCells: [FocalMTableColumns.parentID: parentToken])
                if self.controller.collapsedRowIDs.contains(parentRowID) { self.controller.toggleCollapse(rowID: parentRowID) }
                await self.controller.reloadFromStore(coord)
                self.controller.selectedRowID = childID
                self.controller.lastSyncNote = "已新增子任务"
            } catch {
                self.controller.errorMessage = "新增子任务失败：\(error.localizedDescription)"
            }
        }
    }
}
#endif
