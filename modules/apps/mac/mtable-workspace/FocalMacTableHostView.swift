#if os(macOS)
import AppKit
import FocalDesign
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableMacWorkbench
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
    var sheetTab: FocalMacSheetTab = .tasks
    var revisionOverride: UInt64?
    var widthMode: TableWidthMode = .fitWindow
    var tableStyle: TableVisualStyle = .grid
    var activeTableID: String = FocalMTableIdentifiers.primaryTableID
    var groupHeadersOverride: [Int: GridGroupHeaderInfo]?
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue

    private var themePreset: FocalThemePreset {
        FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeNSView(context: Context) -> HostContainerView {
        let container = HostContainerView(surfaceView: context.coordinator.surfaceView)
        context.coordinator.attach(to: container)
        let groupHeaders = groupHeadersOverride ?? (sheetTab == .tasks ? controller.groupHeadersByRowIndex : [:])
        context.coordinator.apply(snapshot: snapshotOverride ?? controller.renderedSnapshot, hierarchyContext: hierarchyOverride ?? controller.hierarchyContext, mode: controller.mode, colorScheme: colorScheme, themePreset: themePreset, revision: revisionOverride ?? controller.renderRevision, baselineOverlay: baselineOverlay, overlayRevision: overlayRevision, sheetTab: sheetTab, widthMode: widthMode, tableStyle: tableStyle, activeTableID: activeTableID, groupHeaders: groupHeaders)
        return container
    }

    func updateNSView(_ nsView: HostContainerView, context: Context) {
        context.coordinator.controller = controller
        let groupHeaders = groupHeadersOverride ?? (sheetTab == .tasks ? controller.groupHeadersByRowIndex : [:])
        context.coordinator.apply(snapshot: snapshotOverride ?? controller.renderedSnapshot, hierarchyContext: hierarchyOverride ?? controller.hierarchyContext, mode: controller.mode, colorScheme: colorScheme, themePreset: themePreset, revision: revisionOverride ?? controller.renderRevision, baselineOverlay: baselineOverlay, overlayRevision: overlayRevision, sheetTab: sheetTab, widthMode: widthMode, tableStyle: tableStyle, activeTableID: activeTableID, groupHeaders: groupHeaders)
    }

    final class UIDCopyIconOverlay: NSView {
        override var isFlipped: Bool { true }
        var rects: [NSRect] = []
        var tint: NSColor = .secondaryLabelColor
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard !rects.isEmpty,
                  let sym = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 10.5, weight: .medium)) else { return }
            sym.isTemplate = true
            for slot in rects where slot.intersects(dirtyRect) {
                let r = NSRect(x: (slot.midX - 5.5).rounded(), y: (slot.midY - 5.5).rounded(), width: 11, height: 11)
                NSGraphicsContext.saveGraphicsState()
                let img = NSImage(size: r.size)
                img.lockFocus()
                tint.set()
                NSRect(origin: .zero, size: r.size).fill()
                sym.draw(in: NSRect(origin: .zero, size: r.size), from: .zero, operation: .destinationIn, fraction: 1)
                img.unlockFocus()
                img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    @MainActor
    final class HostContainerView: NSView {
        let surfaceView: MTableSurfaceView
        let rowSelectionOverlay = RowMultiSelectOverlay()
        let uidOverlay = UIDCopyIconOverlay()
        let headerReorderOverlay = HeaderColumnReorderOverlay()
        var maxContentWidth: CGFloat?
        var onLayoutChange: (() -> Void)?

        init(surfaceView: MTableSurfaceView) {
            self.surfaceView = surfaceView
            super.init(frame: .zero)
            wantsLayer = true
            [surfaceView, rowSelectionOverlay, uidOverlay, headerReorderOverlay].forEach { addSubview($0) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            applyContentLayout()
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
        weak var container: HostContainerView?

        var snapshot: DatasetSnapshot
        var hierarchyContext: HierarchyTreeRenderContext
        var baselineOverlay: BaselineOverlayContext?
        var mode: FocalMacComplexityMode
        var sheetTab: FocalMacSheetTab = .tasks
        var widthMode: TableWidthMode = .fitWindow
        var tableStyle: TableVisualStyle = .grid
        var activeTableID: String = FocalMTableIdentifiers.primaryTableID
        var lastLaidOutWidth: CGFloat = 0
        var isApplyingLayout = false
        var lastHandledRevealToken: UInt64 = 0
        var geometry: GridGeometryIndex
        var selection: RectangularSelection?
        var scrollX: Double = 0
        var scrollY: Double = 0
        var lastRevision: UInt64 = .max
        var lastOverlayRevision: UInt64 = .max
        var editingTarget: (rowID: RowID, columnID: ColumnID)?
        var activeFieldPopover: NSPopover?
        var activeColumnResize: ColumnResizeDragState?
        var activeHeaderDrag: HeaderColumnDragState?
        var rowDragStartPoint: CGPoint?
        var rowDragAnchorRow: Int?
        var rowDragMarqueeRect: CGRect?
        var customColumnWidths: [ColumnID: Double]
        var groupHeadersByRowIndex: [Int: GridGroupHeaderInfo] = [:]
        var displayOptions: GridDisplayOptions { GridDisplayOptions(isThreeLineStyle: tableStyle == .threeLine, groupHeadersByRowIndex: FocalMacGroupRowSupport.shiftGroupHeaders(groupHeadersByRowIndex, offset: 1), usesSyntheticHeader: true) }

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
            container.onLayoutChange = { [weak self] in self?.handleLayoutResize() }
        }

        func apply(snapshot: DatasetSnapshot, hierarchyContext: HierarchyTreeRenderContext, mode: FocalMacComplexityMode, colorScheme: ColorScheme, themePreset: FocalThemePreset = .defaultPreset, revision: UInt64, baselineOverlay: BaselineOverlayContext?, overlayRevision: UInt64, sheetTab: FocalMacSheetTab = .tasks, widthMode: TableWidthMode = .fitWindow, tableStyle: TableVisualStyle = .grid, activeTableID: String = FocalMTableIdentifiers.primaryTableID, groupHeaders: [Int: GridGroupHeaderInfo] = [:]) {
            applyHostState(snapshot: snapshot, hierarchyContext: hierarchyContext, mode: mode, colorScheme: colorScheme, themePreset: themePreset, revision: revision, baselineOverlay: baselineOverlay, overlayRevision: overlayRevision, sheetTab: sheetTab, widthMode: widthMode, tableStyle: tableStyle, activeTableID: activeTableID, groupHeaders: groupHeaders)
        }

        private func wireSurfaceCallbacks() {
            surfaceView.onMouseDown = { [weak self] event in self?.interceptMouseDown(event) }
            surfaceView.onMouseMoved = { [weak self] event in self?.handleColumnResizeMouseMoved(event) }
            surfaceView.onMouseDragged = { [weak self] event in
                guard let self else { return }
                if self.handleColumnResizeMouseDragged(event) { return }
                if self.handleHeaderDragMouseDragged(event) { return }
                _ = self.handleMultiSelectMouseDragged(event)
            }
            surfaceView.onMouseUp = { [weak self] event in
                guard let self else { return }
                if self.handleColumnResizeMouseUp(event) { return }
                if self.handleHeaderDragMouseUp(event) { return }
                _ = self.handleMultiSelectMouseUp(event)
            }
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
            if sheetTab == .tasks {
                if column.id == FocalMTableColumns.uid { handleUIDClick(coord: coord, rowID: rowID, column: column, point: pt, clickCount: event.clickCount); return }
                if column.id == FocalMTableColumns.sourceMD, event.clickCount == 1 { handleSourceMDClick(coord: coord, rowID: rowID, column: column); return }
                if column.typeID == ExtendedFieldTypeID.filePath.fieldTypeID, event.clickCount >= 2 { handleFilePathDoubleClick(coord: coord, rowID: rowID, column: column); return }
            }
            handleMouseDown(event)
        }

        private func handleUIDClick(coord: CellCoordinate, rowID: RowID, column: ColumnDefinition, point: CGPoint, clickCount: Int) {
            let cellFrame = screenCellFrame(for: coord)
            if clickCount == 1 && CellHitZoneEvaluator.entityActionRect(in: cellFrame).contains(point) {
                selectCell(coord: coord, rowID: rowID, columnID: column.id)
                let raw = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.uid)
                let uid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                let copyVal = uid.isEmpty ? rowID.rawValue : uid
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyVal, forType: .string)
                controller.lastSyncNote = "已复制 ID：\(copyVal)"
                return
            }
            selectCell(coord: coord, rowID: rowID, columnID: column.id)
            if clickCount >= 2 {
                presentUniqueIDInfoPopover(rowID: rowID, screenFrame: cellFrame)
            }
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
    }
}
#endif
