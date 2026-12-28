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

/// Centered paper/full-width container layout, dynamic column-width fitting,
/// and focus-mode exit chrome for the desktop MTable workspace.
@MainActor
extension FocalMacTableHostView.HostContainerView {
    func applyContentLayout() {
        let targetFrame: NSRect
        if let maxW = maxContentWidth, maxW > 0, bounds.width > 0 {
            let contentW = min(bounds.width, maxW)
            let cx = floor((bounds.width - contentW) / 2)
            targetFrame = NSRect(x: cx, y: 0, width: contentW, height: bounds.height)
        } else {
            targetFrame = bounds
        }
        [surfaceView, rowSelectionOverlay, uidOverlay, headerReorderOverlay].forEach {
            if $0.frame != targetFrame { $0.frame = targetFrame }
        }
    }

    func syncContainerBackground(palette: SurfacePalette, isPaperMode: Bool) {
        let bg = isPaperMode ? palette.headerBackground.cgColor : palette.background.cgColor
        if layer?.backgroundColor != bg {
            layer?.backgroundColor = bg
        }
    }
}

@MainActor
extension FocalMacTableHostView.Coordinator {
    var isPrimaryTasksSheet: Bool {
        activeTableID == FocalMTableIdentifiers.primaryTableID && sheetTab == .tasks
    }

    func persistCustomColumnWidthsIfPrimary() {
        guard isPrimaryTasksSheet else { return }
        FocalMacComplexityMode.saveCustomColumnWidths(customColumnWidths, for: mode)
    }

    static func fitTotalWidth(for widthMode: TableWidthMode, viewportWidth: Double) -> Double? {
        switch widthMode {
        case .freeWidth:
            return nil
        case .fitWindow:
            return viewportWidth > 120 ? viewportWidth : nil
        case .a4Portrait, .a4Landscape, .b5Portrait:
            if viewportWidth > 120 { return viewportWidth }
            return widthMode.maxContentWidth
        }
    }

    static func resolvedColumnWidths(
        columns: [ColumnDefinition],
        customWidths: [ColumnID: Double],
        fitTotalWidth: Double?
    ) -> [Double] {
        var widths = columns.map {
            FocalMacComplexityMode.resolvedWidth(for: $0.id, customWidths: customWidths)
        }
        guard let targetW = fitTotalWidth, targetW > 120, !columns.isEmpty else {
            return widths
        }
        let minW = FocalMacComplexityMode.minColumnWidth
        let total = widths.reduce(0, +)
        guard abs(total - targetW) > 0.5 else { return widths }

        let flexIndices = columns.indices.filter { customWidths[columns[$0].id] == nil }
        let customIndices = columns.indices.filter { customWidths[columns[$0].id] != nil }

        if targetW > total {
            let extra = targetW - total
            let pool = flexIndices.isEmpty ? Array(columns.indices) : flexIndices
            let poolWeight = pool.reduce(0.0) { $0 + max(1.0, widths[$1]) }
            let absorbIdx = preferredAbsorbIndex(in: pool, columns: columns, widths: widths)
            var added = 0.0
            for idx in pool where idx != absorbIdx {
                let share = (extra * (max(1.0, widths[idx]) / poolWeight)).rounded()
                widths[idx] += share
                added += share
            }
            widths[absorbIdx] = max(minW, widths[absorbIdx] + (extra - added))
        } else {
            let minTotal = Double(columns.count) * minW
            if targetW <= minTotal {
                return Array(repeating: minW, count: columns.count)
            }
            var remaining = total - targetW
            remaining = shrinkIndices(flexIndices, widths: &widths, deficit: remaining, minW: minW)
            if remaining > 0.5 {
                _ = shrinkIndices(customIndices, widths: &widths, deficit: remaining, minW: minW)
            }
        }
        return widths
    }

    private static func preferredAbsorbIndex(
        in indices: [Int],
        columns: [ColumnDefinition],
        widths: [Double]
    ) -> Int {
        if let titleIdx = indices.first(where: { columns[$0].id == FocalMTableColumns.title || columns[$0].isPrimary }) {
            return titleIdx
        }
        return indices.max(by: { widths[$0] < widths[$1] }) ?? indices[0]
    }

    private static func shrinkIndices(
        _ indices: [Int],
        widths: inout [Double],
        deficit: Double,
        minW: Double
    ) -> Double {
        guard !indices.isEmpty, deficit > 0 else { return deficit }
        let headroom = indices.reduce(0.0) { $0 + max(0.0, widths[$1] - minW) }
        guard headroom > 0.5 else { return deficit }
        let toCut = min(deficit, headroom)
        var cutSoFar = 0.0
        for (offset, idx) in indices.enumerated() {
            let avail = max(0.0, widths[idx] - minW)
            guard avail > 0 else { continue }
            let isLast = (offset == indices.count - 1)
            let desired = isLast ? (toCut - cutSoFar) : (toCut * (avail / headroom)).rounded()
            let actual = min(avail, max(0.0, desired))
            widths[idx] -= actual
            cutSoFar += actual
        }
        return max(0.0, deficit - cutSoFar)
    }

    func applyHostState(
        snapshot: DatasetSnapshot,
        hierarchyContext: HierarchyTreeRenderContext,
        mode: FocalMacComplexityMode,
        colorScheme: ColorScheme,
        themePreset: FocalThemePreset,
        revision: UInt64,
        baselineOverlay: BaselineOverlayContext?,
        overlayRevision: UInt64,
        sheetTab: FocalMacSheetTab,
        widthMode: TableWidthMode,
        tableStyle: TableVisualStyle,
        activeTableID: String,
        groupHeaders: [Int: GridGroupHeaderInfo] = [:]
    ) {
        surfaceView.applyTheme(.preset(Self.surfaceThemeID(colorScheme: colorScheme, themePreset: themePreset)))
        let widthModeChanged = (self.widthMode != widthMode)
        let styleChanged = (self.tableStyle != tableStyle)
        let tableChanged = (self.activeTableID != activeTableID || self.sheetTab != sheetTab)
        let groupHeadersChanged = (self.groupHeadersByRowIndex != groupHeaders)
        let nextMaxW = widthMode.maxContentWidth.map { CGFloat($0) }
        if let container {
            container.maxContentWidth = nextMaxW
            container.syncContainerBackground(palette: surfaceView.palette, isPaperMode: nextMaxW != nil)
            if widthModeChanged || container.surfaceView.frame.width == 0 {
                isApplyingLayout = true
                container.applyContentLayout()
                isApplyingLayout = false
            }
        }
        guard revision != lastRevision || self.mode != mode || overlayRevision != lastOverlayRevision
                || tableChanged || widthModeChanged || styleChanged || groupHeadersChanged else {
            applyPendingRevealIfNeeded()
            renderFrameOnly()
            return
        }
        lastRevision = revision
        lastOverlayRevision = overlayRevision
        self.sheetTab = sheetTab
        self.activeTableID = activeTableID
        self.widthMode = widthMode
        self.tableStyle = tableStyle
        self.snapshot = snapshot
        self.hierarchyContext = hierarchyContext
        self.groupHeadersByRowIndex = groupHeaders
        self.baselineOverlay = baselineOverlay
        if self.mode != mode || tableChanged {
            self.customColumnWidths = isPrimaryTasksSheet
                ? FocalMacComplexityMode.loadCustomColumnWidths(for: mode)
                : [:]
            if tableChanged {
                scrollX = 0
                scrollY = 0
                selection = nil
            }
        }
        self.mode = mode
        let vw = Double(surfaceView.bounds.width)
        lastLaidOutWidth = surfaceView.bounds.width
        self.geometry = Self.makeGeometry(
            snapshot: snapshot,
            mode: mode,
            scale: Double(surfaceView.window?.backingScaleFactor ?? 2.0),
            customWidths: customColumnWidths,
            frozenColumnCount: sheetTab == .contacts ? 2 : mode.frozenColumnCount,
            fitTotalWidth: Self.fitTotalWidth(for: widthMode, viewportWidth: vw)
        )
        clampScroll()
        pushSnapshotAndRender()
        applyPendingRevealIfNeeded()
    }

    func handleLayoutResize() {
        guard !isApplyingLayout else { return }
        let w = surfaceView.bounds.width
        if abs(w - lastLaidOutWidth) > 0.5 {
            lastLaidOutWidth = w
            if widthMode != .freeWidth && w > 120 {
                geometry = Self.makeGeometry(
                    snapshot: snapshot,
                    mode: mode,
                    scale: Double(surfaceView.window?.backingScaleFactor ?? 2.0),
                    customWidths: customColumnWidths,
                    frozenColumnCount: sheetTab == .contacts ? 2 : mode.frozenColumnCount,
                    fitTotalWidth: Self.fitTotalWidth(for: widthMode, viewportWidth: Double(w))
                )
            }
        }
        clampScroll()
        renderFrameOnly()
    }
}

/// Floating exit control rendered in the top-right corner while workbench focus mode is active.
struct FocalMacFocusExitButton: View {
    let onExit: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: onExit) {
            Label("退出专注模式", systemImage: "arrow.down.right.and.arrow.up.left")
                .font(FocalTypography.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary)
        .background(
            Capsule(style: .continuous)
                .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme).opacity(0.94))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(FocalColorPalette.secondaryText.color.opacity(0.3), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 6, y: 2)
        .padding(.top, 10)
        .padding(.trailing, 14)
        .help("退出专注模式并恢复工作台工具栏")
    }
}
#endif
