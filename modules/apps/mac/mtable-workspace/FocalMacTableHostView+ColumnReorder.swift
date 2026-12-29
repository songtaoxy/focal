#if os(macOS)
import AppKit
import Foundation
import MTableKernel
import MTableLayout
import MTableMacWorkbench
import MTableSurface

struct HeaderColumnDragState {
    let sourceColumnID: ColumnID
    let sourceColumnName: String
    let sourceIndex: Int
    let startViewportPoint: CGPoint
    var isDragging: Bool = false
    var targetIndex: Int?
    var ghostX: CGFloat = 0
    var ghostWidth: CGFloat = 96
}

/// Reuses the shared `MTableMacWorkbench.TableHeaderColumnReorderOverlay` view.
typealias HeaderColumnReorderOverlay = TableHeaderColumnReorderOverlay

/// Header drag-to-reorder state machine with 4pt threshold to keep `< 4pt` clicks
/// dedicated to sort toggling while blocking resize boundaries and frozen columns.
@MainActor
extension FocalMacTableHostView.Coordinator {
    static let headerDragThreshold: CGFloat = 4.0

    func beginHeaderDragOrSort(coord: CellCoordinate, event: NSEvent) -> Bool {
        guard coord.row == 0,
              snapshot.schema.columns.indices.contains(coord.column) else { return false }
        let pt = surfaceView.convert(event.locationInWindow, from: nil)
        let col = snapshot.schema.columns[coord.column]
        let frame = screenCellFrame(for: coord)
        activeHeaderDrag = HeaderColumnDragState(
            sourceColumnID: col.id,
            sourceColumnName: col.name,
            sourceIndex: coord.column,
            startViewportPoint: pt,
            isDragging: false,
            targetIndex: nil,
            ghostX: pt.x,
            ghostWidth: max(72, min(180, frame.width))
        )
        return true
    }

    func handleHeaderDragMouseDragged(_ event: NSEvent) -> Bool {
        guard var drag = activeHeaderDrag else { return false }
        let pt = surfaceView.convert(event.locationInWindow, from: nil)
        if !drag.isDragging {
            if hypot(pt.x - drag.startViewportPoint.x, pt.y - drag.startViewportPoint.y) < Self.headerDragThreshold {
                return true
            }
            // Protect frozen leading columns and system columns from being dragged.
            let col = snapshot.schema.columns[drag.sourceIndex]
            guard drag.sourceIndex >= geometry.frozenColumnCount, !col.isSystemColumn else {
                activeHeaderDrag = nil
                return true
            }
            drag.isDragging = true
            NSCursor.closedHand.set()
        }
        let target = computeHeaderDropTarget(viewportX: pt.x, sourceIndex: drag.sourceIndex)
        drag.targetIndex = target.targetIndex
        drag.ghostX = pt.x
        activeHeaderDrag = drag
        updateHeaderReorderOverlay(drag: drag, indicatorX: target.indicatorX)
        return true
    }

    func handleHeaderDragMouseUp(_ event: NSEvent) -> Bool {
        guard let drag = activeHeaderDrag else { return false }
        activeHeaderDrag = nil
        clearHeaderReorderOverlay()
        NSCursor.arrow.set()
        if !drag.isDragging {
            return handleHeaderSortClick(coord: CellCoordinate(row: 0, column: drag.sourceIndex), event: event)
        }
        guard let targetIdx = drag.targetIndex,
              targetIdx != drag.sourceIndex,
              snapshot.schema.columns.indices.contains(targetIdx) else { return true }
        let visibleIDs = snapshot.schema.columns.map(\.id)
        controller.moveColumn(
            tableID: currentTableIDForPopover,
            columnID: drag.sourceColumnID,
            toVisibleIndex: targetIdx,
            visibleColumnIDs: visibleIDs
        )
        return true
    }

    private func computeHeaderDropTarget(viewportX: CGFloat, sourceIndex: Int) -> (targetIndex: Int, indicatorX: CGFloat) {
        let cols = snapshot.schema.columns
        let minCol = min(geometry.frozenColumnCount, max(0, cols.count - 1))
        var chosen = max(minCol, sourceIndex)
        var indicatorX: CGFloat = 0
        for idx in minCol..<cols.count {
            if cols[idx].isSystemColumn { continue }
            let f = screenCellFrame(for: CellCoordinate(row: 0, column: idx))
            if viewportX < f.midX {
                chosen = idx
                indicatorX = f.minX
                return (chosen > sourceIndex ? max(minCol, chosen - 1) : chosen, indicatorX)
            }
            chosen = idx
            indicatorX = f.maxX
        }
        return (chosen, indicatorX)
    }

    private func updateHeaderReorderOverlay(drag: HeaderColumnDragState, indicatorX: CGFloat) {
        guard let overlay = container?.headerReorderOverlay else { return }
        overlay.headerHeight = CGFloat(Self.headerHeight)
        overlay.ghostTitle = drag.sourceColumnName
        overlay.ghostRect = CGRect(
            x: drag.ghostX - drag.ghostWidth / 2,
            y: 2,
            width: drag.ghostWidth,
            height: CGFloat(Self.headerHeight) - 4
        )
        overlay.indicatorX = indicatorX
        overlay.needsDisplay = true
    }

    private func clearHeaderReorderOverlay() {
        container?.headerReorderOverlay.clear()
    }
}
#endif
