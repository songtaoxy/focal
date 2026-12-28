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
        controller.selectSingleRow(rowID, columnID: columnID)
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
        guard !urls.isEmpty else { return false }
        FocalEntityPopoverBridge.shared.storeBookmarks(for: urls)
        let hit = geometry.hitTest(viewportX: point.x, viewportY: point.y, scrollX: scrollX, scrollY: scrollY)
        let targetRowID: RowID? = hit.flatMap { $0.row >= 1 ? snapshot.rowID(at: $0.row - 1) : nil }
        Task { [weak self] in await self?.controller.handleFileURLDrop(urls: urls, targetRowID: targetRowID) }
        return true
    }

    func moveSelection(to coord: CellCoordinate) {
        selection = RectangularSelection(single: coord)
        if coord.row >= 1, coord.column < snapshot.schema.columns.count {
            controller.selectedRowID = snapshot.rowID(at: coord.row - 1)
            controller.selectedColumnID = snapshot.schema.columns[coord.column].id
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
            mode: .modeA, viewportWidth: w, bodyWidth: geometry.contentWidth,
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
        customWidths: [ColumnID: Double] = [:]
    ) -> GridGeometryIndex {
        let colSizes = snapshot.schema.columns.map {
            FocalMacComplexityMode.resolvedWidth(for: $0.id, customWidths: customWidths)
        }
        let rowSizes = [headerHeight] + Array(repeating: rowHeight, count: snapshot.rowCount)
        return GridGeometryIndex(
            rows: PrefixSumAxis(sizes: rowSizes),
            columns: PrefixSumAxis(sizes: colSizes),
            frozenRowCount: 1,
            frozenColumnCount: min(mode.frozenColumnCount, snapshot.schema.columns.count),
            backingScale: scale
        )
    }
}
#endif
