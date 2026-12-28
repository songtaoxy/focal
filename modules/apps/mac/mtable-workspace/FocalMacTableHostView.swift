#if os(macOS)
import AppKit
import FocalDesign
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
    var snapshotOverride: DatasetSnapshot?
    var hierarchyOverride: HierarchyTreeRenderContext?
    var baselineOverlay: BaselineOverlayContext?
    var overlayRevision: UInt64 = 0
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue

    private var themePreset: FocalThemePreset {
        FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeNSView(context: Context) -> HostContainerView {
        let container = HostContainerView(surfaceView: context.coordinator.surfaceView)
        context.coordinator.attach(to: container)
        context.coordinator.apply(snapshot: snapshotOverride ?? controller.renderedSnapshot, hierarchyContext: hierarchyOverride ?? controller.hierarchyContext, mode: controller.mode, colorScheme: colorScheme, themePreset: themePreset, revision: controller.renderRevision, baselineOverlay: baselineOverlay, overlayRevision: overlayRevision)
        return container
    }

    func updateNSView(_ nsView: HostContainerView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.apply(snapshot: snapshotOverride ?? controller.renderedSnapshot, hierarchyContext: hierarchyOverride ?? controller.hierarchyContext, mode: controller.mode, colorScheme: colorScheme, themePreset: themePreset, revision: controller.renderRevision, baselineOverlay: baselineOverlay, overlayRevision: overlayRevision)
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
        var baselineOverlay: BaselineOverlayContext?
        var mode: FocalMacComplexityMode
        var geometry: GridGeometryIndex
        var selection: RectangularSelection?
        var scrollX: Double = 0
        var scrollY: Double = 0
        private var lastRevision: UInt64 = .max
        private var lastOverlayRevision: UInt64 = .max
        var editingTarget: (rowID: RowID, columnID: ColumnID)?
        var activeFieldPopover: NSPopover?
        var activeColumnResize: ColumnResizeDragState?
        var customColumnWidths: [ColumnID: Double]
        private let displayOptions = GridDisplayOptions(usesSyntheticHeader: true)

        init(controller: FocalMacMTableSessionController) {
            self.controller = controller
            self.snapshot = controller.renderedSnapshot
            self.hierarchyContext = controller.hierarchyContext
            self.mode = controller.mode
            self.customColumnWidths = FocalMacComplexityMode.loadCustomColumnWidths(for: controller.mode)
            let initialPreset = FocalThemePreset(rawValue: UserDefaults.standard.string(forKey: FocalDonutDefaults.themePresetUserDefaultsKey) ?? "") ?? .defaultPreset
            self.surfaceView = MTableSurfaceView(frame: .zero, palette: .preset(Self.surfaceThemeID(colorScheme: .light, themePreset: initialPreset)))
            self.geometry = Self.makeGeometry(snapshot: controller.renderedSnapshot, mode: controller.mode, scale: 2.0, customWidths: self.customColumnWidths)
            super.init()
            wireSurfaceCallbacks()
        }

        static func surfaceThemeID(colorScheme: ColorScheme, themePreset: FocalThemePreset) -> SurfaceThemeID {
            colorScheme == .dark ? .yemo : (themePreset == .bingwu ? .bingwu : .baici)
        }

        func attach(to container: HostContainerView) {
            self.container = container
            container.onLayoutChange = { [weak self] in self?.renderFrameOnly() }
        }

        func apply(snapshot: DatasetSnapshot, hierarchyContext: HierarchyTreeRenderContext, mode: FocalMacComplexityMode, colorScheme: ColorScheme, themePreset: FocalThemePreset = .defaultPreset, revision: UInt64, baselineOverlay: BaselineOverlayContext?, overlayRevision: UInt64) {
            surfaceView.applyTheme(.preset(Self.surfaceThemeID(colorScheme: colorScheme, themePreset: themePreset)))
            guard revision != lastRevision || self.mode != mode || overlayRevision != lastOverlayRevision else { renderFrameOnly(); return }
            lastRevision = revision
            lastOverlayRevision = overlayRevision
            self.snapshot = snapshot
            self.hierarchyContext = hierarchyContext
            self.baselineOverlay = baselineOverlay
            if self.mode != mode {
                self.customColumnWidths = FocalMacComplexityMode.loadCustomColumnWidths(for: mode)
            }
            self.mode = mode
            self.geometry = Self.makeGeometry(snapshot: snapshot, mode: mode, scale: Double(surfaceView.window?.backingScaleFactor ?? 2.0), customWidths: customColumnWidths)
            clampScroll()
            pushSnapshotAndRender()
        }

        private func wireSurfaceCallbacks() {
            surfaceView.onMouseDown = { [weak self] event in self?.interceptMouseDown(event) }
            surfaceView.onMouseMoved = { [weak self] event in self?.handleColumnResizeMouseMoved(event) }
            surfaceView.onMouseDragged = { [weak self] event in _ = self?.handleColumnResizeMouseDragged(event) }
            surfaceView.onMouseUp = { [weak self] event in _ = self?.handleColumnResizeMouseUp(event) }
            surfaceView.onMouseExited = { [weak self] _ in self?.handleColumnResizeMouseExited() }
            surfaceView.onRightMouseDown = { [weak self] event in self?.handleRightClick(event) }
            surfaceView.onKeyDown = { [weak self] event in self?.handleKeyDown(event) ?? false }
            surfaceView.onScroll = { [weak self] event in self?.handleScroll(event) }
            surfaceView.onFileURLDragUpdated = { urls, _ in urls.isEmpty ? [] : .copy }
            surfaceView.onFileURLDrop = { [weak self] urls, point in self?.handleDrop(urls: urls, at: point) ?? false }
        }

        private func interceptMouseDown(_ event: NSEvent) {
            let pt = surfaceView.convert(event.locationInWindow, from: nil)
            if handleHeaderResizeMouseDown(at: pt, clickCount: event.clickCount) {
                return
            }
            guard let coord = geometry.hitTest(viewportX: pt.x, viewportY: pt.y, scrollX: scrollX, scrollY: scrollY),
                  coord.row >= 1, let rowID = snapshot.rowID(at: coord.row - 1), coord.column < snapshot.schema.columns.count else {
                handleMouseDown(event); return
            }
            let column = snapshot.schema.columns[coord.column]
            if column.id == FocalMTableColumns.sourceMD, event.clickCount == 1 {
                handleSourceMDClick(coord: coord, rowID: rowID, column: column); return
            }
            if column.typeID == ExtendedFieldTypeID.filePath.fieldTypeID, event.clickCount >= 2 {
                handleFilePathDoubleClick(coord: coord, rowID: rowID, column: column); return
            }
            handleMouseDown(event)
        }

        private func handleSourceMDClick(coord: CellCoordinate, rowID: RowID, column: ColumnDefinition) {
            selectCell(coord: coord, rowID: rowID, columnID: column.id)
            guard let vaultURL = controller.activeVaultRootURL else { return }
            let existing = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.sourceMD)
            let uid = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.uid)
            let bridge = FocalEntityPopoverBridge.shared
            do {
                let res = try FocalEntityPopoverBridge.ensureSourceMarkdown(
                    existingRawPath: existing, uid: uid.isEmpty ? rowID.rawValue : uid,
                    title: controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.title),
                    status: controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.status),
                    vaultRootURL: vaultURL, idIndex: bridge.idIndex(for: vaultURL)
                )
                if res.didCreate || res.relativePath != existing {
                    Task { [weak self] in await self?.controller.setCellValue(rowID: rowID, columnID: FocalMTableColumns.sourceMD, value: res.relativePath) }
                }
                let anchor = surfaceView.window
                let openRes = ExternalEditorLauncher.launch(fileURL: res.url, prefs: bridge.prefs) { url in
                    bridge.openSourceDrawer(fileURL: url, banner: nil, anchorWindow: anchor)
                }
                if openRes.isWarning { bridge.drawerController.setStatus(openRes.message, isWarning: true) }
            } catch {
                bridge.drawerController.setStatus(error.localizedDescription, isWarning: true)
            }
        }

        private func handleFilePathDoubleClick(coord: CellCoordinate, rowID: RowID, column: ColumnDefinition) {
            selectCell(coord: coord, rowID: rowID, columnID: column.id)
            let uid = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.uid)
            FocalEntityPopoverBridge.shared.presentFilePathPopover(
                initialRaw: controller.rawValue(rowID: rowID, columnID: column.id),
                recordID: uid.isEmpty ? rowID.rawValue : uid, vaultRootURL: controller.activeVaultRootURL,
                relativeTo: screenCellFrame(for: coord), of: surfaceView
            ) { [weak self] updated in
                Task { [weak self] in await self?.controller.setCellValue(rowID: rowID, columnID: column.id, value: updated) }
            }
        }

        private func selectCell(coord: CellCoordinate, rowID: RowID, columnID: ColumnID) {
            commitAndEndInlineEdit(save: true)
            dismissActiveFieldPopover()
            selection = RectangularSelection(single: coord)
            controller.selectedRowID = rowID
            controller.selectedColumnID = columnID
            pushSnapshotAndRender()
        }

        private func handleScroll(_ event: NSEvent) {
            if editingTarget != nil { commitAndEndInlineEdit(save: true) }
            dismissActiveFieldPopover()
            scrollX -= Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            scrollY -= Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            clampScroll()
            renderFrameOnly()
        }

        private func handleDrop(urls: [URL], at point: CGPoint) -> Bool {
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
}
#endif
