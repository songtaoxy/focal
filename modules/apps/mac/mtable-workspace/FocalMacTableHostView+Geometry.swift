#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface

/// Geometry, coordinate mapping, scrolling, drop hit-testing, and frame rendering helpers for `FocalMacTableHostView.Coordinator`.
@MainActor
extension FocalMacTableHostView.Coordinator {
    func selectCell(coord: CellCoordinate, rowID: RowID, columnID: ColumnID) {
        commitAndEndInlineEdit(save: true)
        dismissActiveFieldPopover()
        selection = RectangularSelection(single: coord)
        if sheetTab == .contacts {
            controller.contactsSelectedRowID = rowID
            controller.contactsSelectedColumnID = columnID
        } else {
            controller.selectSingleRow(rowID, columnID: columnID)
        }
        pushSnapshotAndRender()
    }

    func handleScroll(_ event: NSEvent) {
        if editingTarget != nil { commitAndEndInlineEdit(save: true) }
        dismissActiveFieldPopover()
        scrollX -= Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
        scrollY -= Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
        clampScroll()
        renderFrameOnly()
    }

    func handleDrop(urls: [URL], at point: CGPoint) -> Bool {
        guard sheetTab == .tasks, !urls.isEmpty else { return false }
        FocalEntityPopoverBridge.shared.storeBookmarks(for: urls)
        let hit = geometry.hitTest(viewportX: point.x, viewportY: point.y, scrollX: scrollX, scrollY: scrollY)
        let targetRowID: RowID? = hit.flatMap { $0.row >= 1 && !isSyntheticDataRow($0.row - 1) ? snapshot.rowID(at: $0.row - 1) : nil }
        Task { [weak self] in await self?.controller.handleFileURLDrop(urls: urls, targetRowID: targetRowID) }
        return true
    }

    func moveSelection(to coord: CellCoordinate) {
        selection = RectangularSelection(single: coord)
        if coord.row >= 1, !isSyntheticDataRow(coord.row - 1), coord.column < snapshot.schema.columns.count {
            let rid = snapshot.rowID(at: coord.row - 1)
            let cid = snapshot.schema.columns[coord.column].id
            if sheetTab == .contacts {
                controller.contactsSelectedRowID = rid
                controller.contactsSelectedColumnID = cid
            } else {
                controller.selectedRowID = rid
                controller.selectedColumnID = cid
            }
        }
        pushSnapshotAndRender()
    }

    func screenCellFrame(for coord: CellCoordinate) -> CGRect {
        let cell = geometry.cellFrame(row: coord.row, column: coord.column)
        let dx = coord.column < geometry.frozenColumnCount ? 0 : scrollX
        let dy = coord.row < geometry.frozenRowCount ? 0 : scrollY
        return CGRect(x: cell.x - dx, y: cell.y - dy, width: cell.width, height: cell.height)
    }

    func clampScroll() {
        let vw = Double(max(0, surfaceView.bounds.width))
        let vh = Double(max(0, surfaceView.bounds.height))
        scrollX = max(0, min(scrollX, max(0, geometry.contentWidth - vw)))
        scrollY = max(0, min(scrollY, max(0, geometry.contentHeight - vh)))
    }

    func pushSnapshotAndRender() {
        surfaceView.show(snapshot: snapshot, selection: selection, hierarchyContext: hierarchyContext, displayOptions: displayOptions, baselineOverlay: baselineOverlay)
        renderFrameOnly()
    }

    func renderFrameOnly() {
        let w = Double(max(1, surfaceView.bounds.width))
        let h = Double(max(1, surfaceView.bounds.height))
        let viewport = GridRect(x: scrollX, y: scrollY, width: w, height: h)
        let firstColW = geometry.columns.count > 0 ? geometry.columns.size(at: 0) : 0
        let widthResult = ViewportWidthSolver.solve(
            mode: .modeA, viewportWidth: w, bodyWidth: w,
            idealWidth: geometry.contentWidth, firstColumnWidth: firstColW, scrollOffsetX: scrollX
        )
        surfaceView.renderFrame(geometry: geometry, viewportRect: viewport, widthResult: widthResult)
        updateRowSelectionOverlay(viewportHeight: h, viewportWidth: w)
        updateUIDCopyOverlay(viewportHeight: h, viewportWidth: w)
    }

    private func updateUIDCopyOverlay(viewportHeight: Double, viewportWidth: Double) {
        guard let overlay = container?.uidOverlay else { return }
        guard let uidCol = snapshot.schema.columns.firstIndex(where: { $0.id == FocalMTableColumns.uid && $0.typeID == .text }),
              snapshot.rowCount > 0 else {
            if !overlay.rects.isEmpty { overlay.rects = []; overlay.needsDisplay = true }
            return
        }
        var rects: [NSRect] = []
        for idx in 0..<snapshot.rowCount {
            if isSyntheticDataRow(idx) { continue }
            let frame = screenCellFrame(for: CellCoordinate(row: idx + 1, column: uidCol))
            if frame.maxY <= Self.headerHeight { continue }
            if frame.minY >= viewportHeight { break }
            if frame.maxX <= 0 || frame.minX >= viewportWidth { continue }
            rects.append(CellHitZoneEvaluator.entityActionRect(in: frame))
        }
        overlay.tint = surfaceView.palette.secondaryText.nsColor.withAlphaComponent(0.75)
        overlay.rects = rects
        overlay.needsDisplay = true
    }

    static func makeGeometry(
        snapshot: DatasetSnapshot,
        mode: FocalMacComplexityMode,
        scale: Double,
        customWidths: [ColumnID: Double] = [:],
        frozenColumnCount: Int? = nil,
        fitTotalWidth: Double? = nil
    ) -> GridGeometryIndex {
        let colSizes = Self.resolvedColumnWidths(
            columns: snapshot.schema.columns,
            customWidths: customWidths,
            fitTotalWidth: fitTotalWidth
        )
        let rowSizes = [headerHeight] + Array(repeating: rowHeight, count: snapshot.rowCount)
        return GridGeometryIndex(
            rows: PrefixSumAxis(sizes: rowSizes),
            columns: PrefixSumAxis(sizes: colSizes),
            frozenRowCount: 1,
            frozenColumnCount: min(frozenColumnCount ?? mode.frozenColumnCount, snapshot.schema.columns.count),
            backingScale: scale
        )
    }

    func cellRawValue(rowID: RowID, columnID: ColumnID) -> String {
        sheetTab == .contacts
            ? controller.contactValue(rowID: rowID, columnID: columnID)
            : controller.rawValue(rowID: rowID, columnID: columnID)
    }

    func writeCellValue(rowID: RowID, columnID: ColumnID, value: String?) async {
        if sheetTab == .contacts {
            await controller.setContactCellValue(rowID: rowID, columnID: columnID, value: value)
        } else {
            await controller.setCellValue(rowID: rowID, columnID: columnID, value: value)
        }
    }

    func applyPendingRevealIfNeeded() {
        guard let target = controller.pendingRevealTarget,
              target.tab == sheetTab,
              target.token != lastHandledRevealToken,
              let rowIdx = (0..<snapshot.rowCount).first(where: { snapshot.rowID(at: $0) == target.rowID }) else { return }
        lastHandledRevealToken = target.token
        let colIdx = target.columnID.flatMap { id in snapshot.schema.columns.firstIndex(where: { $0.id == id }) }
            ?? min(1, max(0, snapshot.schema.columns.count - 1))
        let coord = CellCoordinate(row: rowIdx + 1, column: colIdx)
        selection = RectangularSelection(single: coord)
        if sheetTab == .contacts {
            controller.contactsSelectedRowID = target.rowID
            controller.contactsSelectedColumnID = snapshot.schema.columns[colIdx].id
        } else {
            controller.selectedRowID = target.rowID
            controller.selectedColumnID = snapshot.schema.columns[colIdx].id
        }
        let cell = geometry.cellFrame(row: coord.row, column: coord.column)
        let vw = Double(max(1, surfaceView.bounds.width))
        let vh = Double(max(1, surfaceView.bounds.height))
        if coord.column >= geometry.frozenColumnCount {
            scrollX = (cell.x + cell.width * 0.5) - vw * 0.5
        }
        scrollY = (cell.y + cell.height * 0.5) - vh * 0.5
        clampScroll()
        pushSnapshotAndRender()
        controller.clearPendingRevealTarget(token: target.token)
    }

    func appendJumpToContactItems(to menu: NSMenu, rowID: RowID, column: ColumnDefinition) {
        let isSingle = FocalMTableColumns.peopleSingleColumns.contains(column.id)
        let isMulti = FocalMTableColumns.peopleMultiColumns.contains(column.id)
        guard isSingle || isMulti else { return }
        let raw = controller.rawValue(rowID: rowID, columnID: column.id)
        let tokens = FocalContactPickerItem.parseTokens(raw: raw, isMultiSelect: isMulti)
        guard !tokens.isEmpty else { return }
        let contacts = controller.contactPickerItems
        if tokens.count == 1 {
            let label = FocalContactPickerItem.match(token: tokens[0], in: contacts)?.displayName
                ?? FocalContactReferenceCodec.displayName(from: tokens[0])
            let item = menu.addItem(withTitle: "查看人员『\(label)』", action: #selector(contextJumpToContact(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = [column.id.rawValue, tokens[0]]
        } else {
            let sub = NSMenu(title: "查看人员")
            for token in tokens {
                let label = FocalContactPickerItem.match(token: token, in: contacts)?.displayName
                    ?? FocalContactReferenceCodec.displayName(from: token)
                let subItem = sub.addItem(withTitle: "查看人员『\(label)』", action: #selector(contextJumpToContact(_:)), keyEquivalent: "")
                subItem.target = self; subItem.representedObject = [column.id.rawValue, token]
            }
            let parent = NSMenuItem(title: "查看人员", action: nil, keyEquivalent: "")
            parent.submenu = sub; menu.addItem(parent)
        }
        menu.addItem(.separator())
    }

    func presentContactsContextMenu(event: NSEvent, rowID: RowID, column: ColumnDefinition) {
        let menu = NSMenu(title: "通讯录操作")
        let name = controller.contactValue(rowID: rowID, columnID: FocalMTableColumns.contactName)
        let addItem = menu.addItem(withTitle: "新建人员…", action: #selector(contextNewContact(_:)), keyEquivalent: "")
        addItem.target = self
        if column.typeID == .singleSelect, !column.options.isEmpty {
            let sub = NSMenu(title: column.name)
            for opt in column.options {
                let optItem = sub.addItem(withTitle: opt.label, action: #selector(contextSetOption(_:)), keyEquivalent: "")
                optItem.target = self; optItem.representedObject = [rowID.rawValue, column.id.rawValue, opt.label]
            }
            let parent = NSMenuItem(title: "设置「\(column.name)」", action: nil, keyEquivalent: "")
            parent.submenu = sub; menu.addItem(parent)
        }
        menu.addItem(.separator())
        let delTitle = name.isEmpty ? "删除人员" : "删除人员『\(name)』"
        let delItem = menu.addItem(withTitle: delTitle, action: #selector(contextDeleteContact(_:)), keyEquivalent: "")
        delItem.target = self; delItem.representedObject = rowID.rawValue
        if let target = controller.currentReturnTarget {
            menu.addItem(.separator())
            let retItem = menu.addItem(withTitle: "返回任务『\(target.taskTitle)』 (⌘[)", action: #selector(contextReturnToTask(_:)), keyEquivalent: "")
            retItem.target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: surfaceView)
    }

    @objc func contextJumpToContact(_ sender: NSMenuItem) {
        guard let args = sender.representedObject as? [String], args.count == 2 else { return }
        controller.jumpToContact(matching: args[1], from: ColumnID(args[0]))
    }

    @objc func contextNewContact(_ sender: NSMenuItem) {
        let alert = NSAlert()
        alert.messageText = "新建人员"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = "输入人员姓名"
        alert.accessoryView = input
        alert.addButton(withTitle: "创建"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task { [weak self] in _ = await self?.controller.insertContact(name: name) }
    }

    @objc func contextDeleteContact(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let rid = RowID(raw)
        let name = controller.contactValue(rowID: rid, columnID: FocalMTableColumns.contactName)
        let alert = NSAlert()
        alert.messageText = name.isEmpty ? "删除联系人" : "删除联系人『\(name)』"
        alert.informativeText = "删除后不会自动清空既有任务的历史姓名文本。"
        alert.addButton(withTitle: "删除"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { [weak self] in await self?.controller.deleteContact(rowID: rid) }
    }

    @objc func contextReturnToTask(_ sender: NSMenuItem) {
        controller.returnToSourceTask()
    }
}
#endif
