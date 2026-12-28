#if os(macOS)
import AppKit
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface

struct ColumnResizeDragState: Equatable {
    let columnIndex: Int
    let columnID: ColumnID
    let startViewportX: Double
    let startWidth: Double
}

extension FocalMacTableHostView.Coordinator {
    func handleHeaderResizeMouseDown(at point: CGPoint, clickCount: Int) -> Bool {
        guard let colIdx = geometry.hitTestColumnResizeBoundary(
            viewportX: Double(point.x),
            viewportY: Double(point.y),
            scrollX: scrollX
        ),
        snapshot.schema.columns.indices.contains(colIdx) else {
            return false
        }

        commitAndEndInlineEdit(save: true)
        dismissActiveFieldPopover()

        let column = snapshot.schema.columns[colIdx]
        if clickCount >= 2 {
            resetColumnWidth(for: column.id)
            NSCursor.resizeLeftRight.set()
            return true
        }

        activeColumnResize = ColumnResizeDragState(
            columnIndex: colIdx,
            columnID: column.id,
            startViewportX: Double(point.x),
            startWidth: geometry.columns.size(at: colIdx)
        )
        NSCursor.resizeLeftRight.set()
        return true
    }

    func handleColumnResizeMouseDragged(_ event: NSEvent) -> Bool {
        guard let drag = activeColumnResize else { return false }
        let point = surfaceView.convert(event.locationInWindow, from: nil)
        let delta = Double(point.x) - drag.startViewportX
        let clamped = FocalMacComplexityMode.clampColumnWidth(drag.startWidth + delta)
        customColumnWidths[drag.columnID] = clamped
        rebuildGeometryAndRender()
        NSCursor.resizeLeftRight.set()
        return true
    }

    func handleColumnResizeMouseUp(_ event: NSEvent) -> Bool {
        guard activeColumnResize != nil else { return false }
        activeColumnResize = nil
        persistCustomColumnWidthsIfPrimary()
        updateResizeCursor(for: event)
        return true
    }

    func handleColumnResizeMouseMoved(_ event: NSEvent) {
        if activeColumnResize != nil {
            NSCursor.resizeLeftRight.set()
            return
        }
        updateResizeCursor(for: event)
    }

    func handleColumnResizeMouseExited() {
        if activeColumnResize == nil {
            NSCursor.arrow.set()
        }
    }

    func resetColumnWidth(for columnID: ColumnID) {
        guard customColumnWidths.removeValue(forKey: columnID) != nil else { return }
        persistCustomColumnWidthsIfPrimary()
        rebuildGeometryAndRender()
    }

    private func updateResizeCursor(for event: NSEvent) {
        let point = surfaceView.convert(event.locationInWindow, from: nil)
        let onBoundary = geometry.hitTestColumnResizeBoundary(
            viewportX: Double(point.x),
            viewportY: Double(point.y),
            scrollX: scrollX
        ) != nil
        if onBoundary {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func rebuildGeometryAndRender() {
        let scale = Double(surfaceView.window?.backingScaleFactor ?? 2.0)
        geometry = Self.makeGeometry(
            snapshot: snapshot,
            mode: mode,
            scale: scale,
            customWidths: customColumnWidths,
            frozenColumnCount: sheetTab == .contacts ? 2 : mode.frozenColumnCount,
            fitTotalWidth: Self.fitTotalWidth(for: widthMode, viewportWidth: Double(surfaceView.bounds.width))
        )
        clampScroll()
        renderFrameOnly()
    }
}
#endif
