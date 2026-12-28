#if os(macOS)
import AppKit
import FocalDesign
import FocalVaultBridge
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench
import SwiftUI

/// Controlled single-line domain workbench bar (`apple-native-design` <=1 row exception)
/// wrapping `MTableMacWorkbench.WorkspaceWorkbenchBarView` below the main top toolbar.
struct FocalMacWorkbenchBarHost: NSViewRepresentable {
    @ObservedObject var controller: FocalMacMTableSessionController
    let totalRows: Int
    let matchedRows: Int
    let visibleColumns: Int
    let totalColumns: Int
    @Binding var showTabStrip: Bool
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue

    private var themePreset: FocalThemePreset {
        FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, showTabStrip: $showTabStrip)
    }

    func makeNSView(context: Context) -> WorkspaceWorkbenchBarView {
        let bar = WorkspaceWorkbenchBarView(frame: .zero)
        context.coordinator.bind(bar: bar)
        context.coordinator.sync(
            bar: bar,
            totalRows: totalRows,
            matchedRows: matchedRows,
            visibleColumns: visibleColumns,
            totalColumns: totalColumns,
            colorScheme: colorScheme,
            themePreset: themePreset,
            showTabStrip: showTabStrip
        )
        return bar
    }

    func updateNSView(_ nsView: WorkspaceWorkbenchBarView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.showTabStripBinding = $showTabStrip
        context.coordinator.sync(
            bar: nsView,
            totalRows: totalRows,
            matchedRows: matchedRows,
            visibleColumns: visibleColumns,
            totalColumns: totalColumns,
            colorScheme: colorScheme,
            themePreset: themePreset,
            showTabStrip: showTabStrip
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        var controller: FocalMacMTableSessionController
        var showTabStripBinding: Binding<Bool>
        weak var barView: WorkspaceWorkbenchBarView?
        weak var hostWindowOverride: NSWindow?
        var currentPalette: SurfacePalette = .preset(.baici)
        private var lastTableID: String = ""

        init(controller: FocalMacMTableSessionController, showTabStrip: Binding<Bool>) {
            self.controller = controller
            self.showTabStripBinding = showTabStrip
        }

        var activeTableID: String { controller.activeTableID }
        var hostWindow: NSWindow? {
            hostWindowOverride
                ?? barView?.window
                ?? NSApp.keyWindow
                ?? NSApp.mainWindow
                ?? NSApp.windows.first(where: { $0.isVisible && !($0 is NSPanel) })
        }

        func syncThemePalette(colorScheme: ColorScheme, themePreset: FocalThemePreset) {
            currentPalette = SurfacePalette.preset(
                FocalMacTableHostView.Coordinator.surfaceThemeID(colorScheme: colorScheme, themePreset: themePreset)
            )
        }

        func popUpMenu(_ menu: NSMenu, anchor: NSView?) {
            if let anchor, anchor.window != nil {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
            } else {
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        }

        func bind(bar: WorkspaceWorkbenchBarView) {
            self.barView = bar
            bar.onSearchChanged = { [weak self] query in
                self?.controller.mutateActiveWorkbenchState { state in
                    state.searchQuery = query
                    state.currentPage = 0
                }
            }
            bar.onOpenFilterSheet = { [weak self] in self?.openFilterSheet() }
            bar.onShowViewsMenu = { [weak self] anchor in self?.showViewsMenu(anchor: anchor) }
            bar.onSelectQuickViewTab = { [weak self] item in
                guard let self else { return }
                self.controller.selectWorkbenchView(tableID: self.activeTableID, viewID: item.id)
            }
            bar.onQuickCreateView = { [weak self] _ in self?.promptCreateView() }
            bar.onToggleTabStrip = { [weak self] in
                guard let self else { return }
                self.showTabStripBinding.wrappedValue.toggle()
            }
            bar.onOpenFieldsSheet = { [weak self] in self?.openFieldsSheet() }
            bar.onShowGroupMenu = { [weak self] anchor in self?.showGroupMenu(anchor: anchor) }
            bar.onOpenStatsSheet = { [weak self] in self?.openStatsSheet() }
            bar.onShowSummaryMenu = { [weak self] anchor in self?.showSummaryMenu(anchor: anchor) }
            bar.onShowStatusMenu = { [weak self] anchor in self?.showStatusMenu(anchor: anchor) }
            bar.onShowStyleMenu = { [weak self] anchor in self?.showStyleMenu(anchor: anchor) }
            bar.onShowWidthMenu = { [weak self] anchor in self?.showWidthMenu(anchor: anchor) }
            bar.onShowExportMenu = { [weak self] anchor in self?.showExportMenu(anchor: anchor) }
            bar.onToggleFocusMode = { [weak self] in
                self?.controller.mutateActiveWorkbenchState { state in
                    state.isFocusMode.toggle()
                }
            }
            bar.onShowMoreMenu = { [weak self] anchor in self?.showMoreMenu(anchor: anchor) }
        }

        func sync(
            bar: WorkspaceWorkbenchBarView,
            totalRows: Int,
            matchedRows: Int,
            visibleColumns: Int,
            totalColumns: Int,
            colorScheme: ColorScheme,
            themePreset: FocalThemePreset,
            showTabStrip: Bool
        ) {
            let tid = activeTableID
            if tid != lastTableID {
                lastTableID = tid
                controller.ensureWorkbenchLoaded(for: tid)
            }
            let palette = SurfacePalette.preset(
                FocalMacTableHostView.Coordinator.surfaceThemeID(colorScheme: colorScheme, themePreset: themePreset)
            )
            currentPalette = palette
            bar.applyTheme(palette)

            let state = controller.activeWorkbenchState(for: tid)
            bar.sync(
                state: state,
                totalRows: totalRows,
                matchedRows: matchedRows,
                visibleColumns: visibleColumns,
                totalColumns: totalColumns
            )
            let items = controller.workbenchController.viewSpaceItems(for: tid)
            let activeID = controller.workbenchController.activeViewID(for: tid)
            let activeItem = activeID.flatMap { id in items.first(where: { $0.id == id }) }
            let viewTitle = activeItem?.name ?? state.activeViewName
            let viewSymbol = activeItem.map { bar.viewKindSymbolProvider($0.kind) } ?? "tablecells"
            let isCustom = activeItem.map { !$0.metadata.isBuiltin } ?? false
            bar.syncViewSpaceChrome(
                title: viewTitle,
                symbolName: viewSymbol,
                isDirty: false,
                isCustomActive: isCustom,
                tabs: items,
                activeViewID: activeID,
                showTabStrip: showTabStrip
            )
        }
    }
}
#endif
