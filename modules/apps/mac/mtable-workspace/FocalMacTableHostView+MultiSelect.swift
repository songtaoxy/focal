#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface

/// Translucent hit-test-transparent overlay highlighting multi-selected rows and drag-box marquee rectangles.
final class RowMultiSelectOverlay: NSView {
    override var isFlipped: Bool { true }
    var rowBands: [NSRect] = []
    var marqueeRect: NSRect?
    var accentColor: NSColor = .controlAccentColor

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if !rowBands.isEmpty {
            accentColor.withAlphaComponent(0.11).setFill()
            let barFill = accentColor.withAlphaComponent(0.85)
            for band in rowBands where band.intersects(dirtyRect) {
                band.fill()
                barFill.setFill()
                NSRect(x: 0, y: band.minY, width: 2.5, height: band.height).fill()
                accentColor.withAlphaComponent(0.11).setFill()
            }
        }
        if let marquee = marqueeRect, marquee.width > 1 || marquee.height > 1 {
            accentColor.withAlphaComponent(0.10).setFill()
            marquee.fill()
            accentColor.withAlphaComponent(0.55).setStroke()
            let path = NSBezierPath(rect: marquee.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1.0
            path.stroke()
        }
    }
}

extension FocalMacTableHostView.Coordinator {
    func applyClickSelection(event: NSEvent, coord: CellCoordinate, rowID: RowID, columnID: ColumnID) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift])
        selection = RectangularSelection(single: coord)
        if flags.contains(.shift) {
            controller.selectRowRange(to: rowID, columnID: columnID)
            rowDragStartPoint = nil
            rowDragAnchorRow = nil
            rowDragMarqueeRect = nil
            pushSnapshotAndRender()
            return true
        }
        if flags.contains(.command) {
            controller.toggleRowInSelection(rowID, columnID: columnID)
            rowDragStartPoint = nil
            rowDragAnchorRow = nil
            rowDragMarqueeRect = nil
            pushSnapshotAndRender()
            return true
        }
        controller.selectSingleRow(rowID, columnID: columnID)
        rowDragStartPoint = surfaceView.convert(event.locationInWindow, from: nil)
        rowDragAnchorRow = coord.row
        rowDragMarqueeRect = nil
        pushSnapshotAndRender()
        return false
    }

    func handleMultiSelectMouseDragged(_ event: NSEvent) -> Bool {
        guard let startPt = rowDragStartPoint, let anchorRow = rowDragAnchorRow, snapshot.rowCount > 0 else {
            return false
        }
        let currentPt = surfaceView.convert(event.locationInWindow, from: nil)
        let distance = hypot(currentPt.x - startPt.x, currentPt.y - startPt.y)
        guard distance > 6 else { return false }

        let minY = max(Self.headerHeight, min(startPt.y, currentPt.y))
        let maxY = max(minY, max(startPt.y, currentPt.y))
        let minX = max(0, min(startPt.x, currentPt.x))
        let maxX = max(minX, max(startPt.x, currentPt.x))
        rowDragMarqueeRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

        let topRowIdx = max(0, min(snapshot.rowCount - 1, Int(floor((minY + scrollY - Self.headerHeight) / Self.rowHeight))))
        let botRowIdx = max(0, min(snapshot.rowCount - 1, Int(floor((maxY + scrollY - Self.headerHeight) / Self.rowHeight))))
        var ids = Set<RowID>()
        var focusID: RowID?
        if topRowIdx <= botRowIdx {
            for idx in topRowIdx...botRowIdx {
                guard !isSyntheticDataRow(idx), let rid = snapshot.rowID(at: idx) else { continue }
                ids.insert(rid)
                focusID = rid
            }
        }
        let anchorIdx = max(0, min(snapshot.rowCount - 1, anchorRow - 1))
        let anchorID = isSyntheticDataRow(anchorIdx) ? ids.first : snapshot.rowID(at: anchorIdx)
        if !ids.isEmpty {
            controller.selectRows(ids, anchor: anchorID, focus: focusID)
        }
        updateRowSelectionOverlay(viewportHeight: Double(surfaceView.bounds.height), viewportWidth: Double(surfaceView.bounds.width))
        return true
    }

    func handleMultiSelectMouseUp(_ event: NSEvent) -> Bool {
        let hadDrag = rowDragMarqueeRect != nil
        rowDragStartPoint = nil
        rowDragAnchorRow = nil
        rowDragMarqueeRect = nil
        if hadDrag {
            updateRowSelectionOverlay(viewportHeight: Double(surfaceView.bounds.height), viewportWidth: Double(surfaceView.bounds.width))
        }
        return hadDrag
    }

    func handleMultiSelectKeyDown(_ event: NSEvent) -> Bool {
        guard editingTarget == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
            controller.selectAllVisibleRows()
            renderFrameOnly()
            return true
        }
        if event.keyCode == 53 {
            if !controller.selectedRowIDs.isEmpty || controller.selectedRowID != nil {
                controller.clearSelection()
                selection = nil
                pushSnapshotAndRender()
                return true
            }
            return false
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            if !controller.orderedSelectedRowIDs.isEmpty {
                controller.requestDeleteSelectedRows()
                return true
            }
            return false
        }
        return false
    }

    func updateRowSelectionOverlay(viewportHeight: Double, viewportWidth: Double) {
        guard let overlay = container?.rowSelectionOverlay else { return }
        let selected = controller.selectedRowIDs
        var bands: [NSRect] = []
        if selected.count > 1 || rowDragMarqueeRect != nil {
            for idx in 0..<snapshot.rowCount {
                guard !isSyntheticDataRow(idx), let rid = snapshot.rowID(at: idx), selected.contains(rid) else { continue }
                let y = Self.headerHeight + Double(idx) * Self.rowHeight - scrollY
                if y + Self.rowHeight <= Self.headerHeight { continue }
                if y >= viewportHeight { break }
                bands.append(NSRect(x: 0, y: y, width: viewportWidth, height: Self.rowHeight))
            }
        }
        overlay.accentColor = .controlAccentColor
        overlay.rowBands = bands
        overlay.marqueeRect = rowDragMarqueeRect
        overlay.needsDisplay = true
    }

    func presentBatchContextMenu(event: NSEvent) {
        let count = controller.selectedRowIDs.count
        let menu = NSMenu(title: "批量操作（已选 \(count) 条）")
        let doneItem = menu.addItem(withTitle: "批量标记完成（\(count) 条）", action: #selector(contextBatchMarkDone(_:)), keyEquivalent: "")
        doneItem.target = self
        let todoItem = menu.addItem(withTitle: "批量设为待办（\(count) 条）", action: #selector(contextBatchMarkTodo(_:)), keyEquivalent: "")
        todoItem.target = self

        let schemaLookup = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
        for (colID, label) in [(FocalMTableColumns.status, "状态"), (FocalMTableColumns.priority, "优先级")] {
            guard let def = schemaLookup[colID], !def.options.isEmpty else { continue }
            let sub = NSMenu(title: label)
            for opt in def.options {
                let item = sub.addItem(withTitle: opt.label, action: #selector(contextBatchSetField(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [colID.rawValue, opt.label]
            }
            let parent = NSMenuItem(title: "批量设置「\(label)」", action: nil, keyEquivalent: "")
            parent.submenu = sub
            menu.addItem(parent)
        }
        let moveRootItem = menu.addItem(withTitle: "批量移至顶层（清空父任务）", action: #selector(contextBatchMoveToRoot(_:)), keyEquivalent: "")
        moveRootItem.target = self
        menu.addItem(.separator())
        let clearItem = menu.addItem(withTitle: "取消选择", action: #selector(contextClearSelection(_:)), keyEquivalent: "")
        clearItem.target = self
        let deleteItem = menu.addItem(withTitle: "删除已选 \(count) 条…", action: #selector(contextDeleteSelected(_:)), keyEquivalent: "")
        deleteItem.target = self
        NSMenu.popUpContextMenu(menu, with: event, for: surfaceView)
    }

    @objc func contextBatchMarkDone(_ sender: NSMenuItem) {
        Task { [weak self] in await self?.controller.batchSetStatus(to: "done") }
    }

    @objc func contextBatchMarkTodo(_ sender: NSMenuItem) {
        Task { [weak self] in await self?.controller.batchSetStatus(to: "todo") }
    }

    @objc func contextBatchSetField(_ sender: NSMenuItem) {
        guard let args = sender.representedObject as? [String], args.count == 2 else { return }
        Task { [weak self] in await self?.controller.batchUpdateField(columnID: ColumnID(args[0]), value: args[1]) }
    }

    @objc func contextBatchMoveToRoot(_ sender: NSMenuItem) {
        Task { [weak self] in await self?.controller.batchUpdateField(columnID: FocalMTableColumns.parentID, value: nil) }
    }

    @objc func contextClearSelection(_ sender: NSMenuItem) {
        controller.clearSelection()
        selection = nil
        pushSnapshotAndRender()
    }

    @objc func contextSelectAllForBatch(_ sender: NSMenuItem) {
        controller.selectAllVisibleRows()
        pushSnapshotAndRender()
    }

    @objc func contextDeleteSelected(_ sender: NSMenuItem) {
        controller.requestDeleteSelectedRows()
    }

    @objc func contextDeleteSingleRow(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        controller.requestDeleteRows([RowID(raw)])
    }
}
#endif
