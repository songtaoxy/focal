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
        guard let coord = geometry.hitTest(viewportX: pt.x, viewportY: pt.y, scrollX: scrollX, scrollY: scrollY),
              coord.row >= 1,
              let rowID = snapshot.rowID(at: coord.row - 1),
              coord.column < snapshot.schema.columns.count else {
            selection = nil
            pushSnapshotAndRender()
            return
        }
        let column = snapshot.schema.columns[coord.column]
        let cellFrame = screenCellFrame(for: coord)
        if surfaceView.hitTestHierarchyDisclosure(at: pt, row: coord.row - 1, column: coord.column, cellFrame: cellFrame) != nil {
            controller.toggleCollapse(rowID: rowID)
            return
        }
        selection = RectangularSelection(single: coord)
        controller.selectedRowID = rowID
        controller.selectedColumnID = column.id
        pushSnapshotAndRender()

        if column.id == FocalMTableColumns.status, event.clickCount == 1 {
            Task { [weak self] in await self?.controller.toggleRowDone(rowID: rowID) }
            return
        }
        if column.id == FocalMTableColumns.isPrivate, event.clickCount == 1 {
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
              coord.row >= 1,
              let rowID = snapshot.rowID(at: coord.row - 1),
              coord.column < snapshot.schema.columns.count else { return }
        let column = snapshot.schema.columns[coord.column]
        selection = RectangularSelection(single: coord)
        controller.selectedRowID = rowID
        controller.selectedColumnID = column.id
        pushSnapshotAndRender()

        let menu = NSMenu(title: "任务操作")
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
        NSMenu.popUpContextMenu(menu, with: event, for: surfaceView)
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard editingTarget == nil, let current = selection?.anchor else { return false }
        let maxRow = max(1, snapshot.rowCount)
        let maxCol = max(0, snapshot.schema.columns.count - 1)
        switch event.keyCode {
        case 126: moveSelection(to: CellCoordinate(row: max(1, current.row - 1), column: current.column)); return true
        case 125: moveSelection(to: CellCoordinate(row: min(maxRow, current.row + 1), column: current.column)); return true
        case 123: moveSelection(to: CellCoordinate(row: current.row, column: max(0, current.column - 1))); return true
        case 124: moveSelection(to: CellCoordinate(row: current.row, column: min(maxCol, current.column + 1))); return true
        case 36:
            guard current.row >= 1, let rowID = snapshot.rowID(at: current.row - 1), current.column < snapshot.schema.columns.count else { return false }
            beginEdit(coord: current, rowID: rowID, column: snapshot.schema.columns[current.column], screenFrame: screenCellFrame(for: current))
            return true
        case 49:
            guard current.row >= 1, let rowID = snapshot.rowID(at: current.row - 1) else { return false }
            Task { [weak self] in await self?.controller.toggleRowDone(rowID: rowID) }
            return true
        default: return false
        }
    }

    func beginEdit(coord: CellCoordinate, rowID: RowID, column: ColumnDefinition, screenFrame: CGRect) {
        guard !column.isReadOnly else { return }
        if presentFieldPopoverIfNeeded(coord: coord, rowID: rowID, column: column, screenFrame: screenFrame) {
            return
        }
        let initial = controller.rawValue(rowID: rowID, columnID: column.id)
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
            await self?.controller.setCellValue(rowID: target.rowID, columnID: target.columnID, value: trimmed.isEmpty ? nil : trimmed)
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
        Task { [weak self] in await self?.controller.setCellValue(rowID: RowID(args[0]), columnID: ColumnID(args[1]), value: args[2]) }
    }
}
#endif
