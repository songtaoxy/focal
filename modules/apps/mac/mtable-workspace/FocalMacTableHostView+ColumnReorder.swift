#if os(macOS)
import AppKit
import Foundation
import MTableKernel
import MTableLayout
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

/// Translucent header ghost pill and vertical insertion line drawn while dragging a column header.
final class HeaderColumnReorderOverlay: NSView {
    override var isFlipped: Bool { true }
    var indicatorX: CGFloat?
    var ghostRect: CGRect?
    var ghostTitle: String = ""
    var headerHeight: CGFloat = 32

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        if let rect = ghostRect {
            let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1.25
            path.stroke()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
            let text = ghostTitle as NSString
            let size = text.size(withAttributes: attrs)
            let tx = rect.minX + max(8, (rect.width - size.width) / 2)
            let ty = rect.minY + (rect.height - size.height) / 2
            text.draw(in: NSRect(x: tx, y: ty, width: max(0, rect.width - 12), height: size.height), withAttributes: attrs)
        }
        if let x = indicatorX {
            let bar = NSRect(x: (x - 1.25).rounded(), y: 0, width: 2.5, height: max(bounds.height, headerHeight))
            NSColor.controlAccentColor.setFill()
            bar.fill()
        }
    }
}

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
        guard let overlay = container?.headerReorderOverlay else { return }
        overlay.ghostRect = nil
        overlay.indicatorX = nil
        overlay.needsDisplay = true
    }
}
#endif
