#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface
import SwiftUI

/// Desktop grid host mounting `MTableSurfaceView` with single-instance TextKit 2 inline editing,
/// `parent_id` disclosure folding, status toggle联动 (`progress=100`/`done`), and `onFileURLDrop`.
struct FocalMacTableHostView: NSViewRepresentable {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> HostContainerView {
        let container = HostContainerView(surfaceView: context.coordinator.surfaceView)
        context.coordinator.attach(to: container)
        context.coordinator.apply(
            snapshot: controller.renderedSnapshot,
            hierarchyContext: controller.hierarchyContext,
            mode: controller.mode,
            colorScheme: colorScheme,
            revision: controller.renderRevision
        )
        return container
    }

    func updateNSView(_ nsView: HostContainerView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.apply(
            snapshot: controller.renderedSnapshot,
            hierarchyContext: controller.hierarchyContext,
            mode: controller.mode,
            colorScheme: colorScheme,
            revision: controller.renderRevision
        )
    }

    @MainActor
    final class HostContainerView: NSView {
        let surfaceView: MTableSurfaceView
        var onLayoutChange: (() -> Void)?

        init(surfaceView: MTableSurfaceView) {
            self.surfaceView = surfaceView
            super.init(frame: .zero)
            wantsLayer = true
            addSubview(surfaceView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            surfaceView.frame = bounds
            onLayoutChange?()
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        static let headerHeight: Double = 32
        static let rowHeight: Double = 34

        var controller: FocalMacMTableSessionController
        let surfaceView: MTableSurfaceView
        let editorHost = SingleCellEditorHost()
        private weak var container: HostContainerView?

        var snapshot: DatasetSnapshot
        var hierarchyContext: HierarchyTreeRenderContext
        var mode: FocalMacComplexityMode
        var geometry: GridGeometryIndex
        var selection: RectangularSelection?
        var scrollX: Double = 0
        var scrollY: Double = 0
        private var lastRevision: UInt64 = .max
        var editingTarget: (rowID: RowID, columnID: ColumnID)?
        private let displayOptions = GridDisplayOptions(usesSyntheticHeader: true)

        init(controller: FocalMacMTableSessionController) {
            self.controller = controller
            self.snapshot = controller.renderedSnapshot
            self.hierarchyContext = controller.hierarchyContext
            self.mode = controller.mode
            self.surfaceView = MTableSurfaceView(frame: .zero, palette: .preset(.baici))
            self.geometry = Self.makeGeometry(snapshot: controller.renderedSnapshot, mode: controller.mode, scale: 2.0)
            super.init()
            wireSurfaceCallbacks()
        }

        func attach(to container: HostContainerView) {
            self.container = container
            container.onLayoutChange = { [weak self] in self?.renderFrameOnly() }
        }

        func apply(
            snapshot: DatasetSnapshot,
            hierarchyContext: HierarchyTreeRenderContext,
            mode: FocalMacComplexityMode,
            colorScheme: ColorScheme,
            revision: UInt64
        ) {
            let palette: SurfacePalette = (colorScheme == .dark) ? .preset(.yemo) : .preset(.baici)
            surfaceView.applyTheme(palette)
            guard revision != lastRevision || self.mode != mode else {
                renderFrameOnly()
                return
            }
            lastRevision = revision
            self.snapshot = snapshot
            self.hierarchyContext = hierarchyContext
            self.mode = mode
            let scale = Double(surfaceView.window?.backingScaleFactor ?? 2.0)
            self.geometry = Self.makeGeometry(snapshot: snapshot, mode: mode, scale: scale)
            clampScroll()
            pushSnapshotAndRender()
        }

        private func wireSurfaceCallbacks() {
            surfaceView.onMouseDown = { [weak self] event in self?.handleMouseDown(event) }
            surfaceView.onRightMouseDown = { [weak self] event in self?.handleRightClick(event) }
            surfaceView.onKeyDown = { [weak self] event in self?.handleKeyDown(event) ?? false }
            surfaceView.onScroll = { [weak self] event in self?.handleScroll(event) }
            surfaceView.onFileURLDragUpdated = { urls, _ in urls.isEmpty ? [] : .copy }
            surfaceView.onFileURLDrop = { [weak self] urls, point in self?.handleDrop(urls: urls, at: point) ?? false }
        }

        private func handleScroll(_ event: NSEvent) {
            if editingTarget != nil { commitAndEndInlineEdit(save: true) }
            scrollX -= Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            scrollY -= Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            clampScroll()
            renderFrameOnly()
        }

        private func handleDrop(urls: [URL], at point: CGPoint) -> Bool {
            guard !urls.isEmpty else { return false }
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
            surfaceView.show(snapshot: snapshot, selection: selection, hierarchyContext: hierarchyContext, displayOptions: displayOptions)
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
        }

        private static func makeGeometry(snapshot: DatasetSnapshot, mode: FocalMacComplexityMode, scale: Double) -> GridGeometryIndex {
            let colSizes = snapshot.schema.columns.map { FocalMacComplexityMode.defaultWidth(for: $0.id) }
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
}
#endif
