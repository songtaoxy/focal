#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench

/// Modal sheet presentations triggered by `FocalMacWorkbenchBarHost`
/// (filter, fields manager, stats, and views manager).
@MainActor
extension FocalMacWorkbenchBarHost.Coordinator {
    func openFilterSheet() {
        guard let window = hostWindow else { return }
        let tid = activeTableID
        let schema = controller.currentTableSchema(for: tid)
        let state = controller.activeWorkbenchState(for: tid)
        let vc = TableFilterSheetController(
            columns: schema.columns,
            rules: state.filterRules,
            palette: currentPalette
        ) { [weak self] nextRules in
            guard let self, let nextRules else { return }
            self.controller.mutateActiveWorkbenchState { state in
                state.filterRules = nextRules
                state.currentPage = 0
            }
        }
        presentSheet(vc, title: "筛选条件", on: window)
    }

    func openFieldsSheet() {
        guard let window = hostWindow else { return }
        let tid = activeTableID
        let schema = controller.currentTableSchema(for: tid)
        let state = controller.activeWorkbenchState(for: tid)
        let vc = TableFieldsManagerSheetController(
            columns: schema.columns,
            hiddenIDs: state.hiddenColumnIDs,
            columnOrder: state.columnOrder,
            visibleSystemColumns: state.visibleSystemColumns,
            showRowNumberOverride: state.showRowNumberOverride,
            isLocked: state.isLocked,
            palette: currentPalette,
            onApply: { [weak self] nextHidden in
                guard let self, let nextHidden else { return }
                let currentOrder = self.controller.workbenchController.workbenchState(for: tid).columnOrder
                self.controller.setColumnsVisibilityAndOrder(
                    hiddenIDs: nextHidden, columnOrder: currentOrder, for: tid
                )
            },
            onApplyOrder: { [weak self] nextHidden, nextOrder in
                guard let self, let nextHidden else { return }
                self.controller.setColumnsVisibilityAndOrder(
                    hiddenIDs: nextHidden, columnOrder: nextOrder, for: tid
                )
            },
            onSystemColumnsChange: { [weak self] nextSys, rowNumOverride in
                guard let self else { return }
                self.controller.workbenchController.updateWorkbenchState(for: tid) { state in
                    state.visibleSystemColumns = nextSys
                    state.showRowNumberOverride = rowNumOverride
                }
                self.controller.persistActiveCustomViewState(tableID: tid)
                self.controller.notifyWorkbenchChanged(for: tid)
            },
            onAddColumn: { [weak self] in self?.promptAddColumn() }
        )
        presentSheet(vc, title: "字段管理", on: window)
    }

    func openStatsSheet() {
        guard let window = hostWindow else { return }
        let tid = activeTableID
        guard let snap = controller.snapshot(for: tid) else { return }
        let state = controller.activeWorkbenchState(for: tid)
        let proj = TableWorkbenchProjector.project(rawSnapshot: snap, state: state, frozenHeader: false)
        let stats = TableWorkbenchProjector.computeColumnStats(snapshot: proj.projectedSnapshot, frozenHeader: false)
        let vc = TableStatsSheetController(
            stats: stats,
            totalRows: proj.totalDataRows,
            matchedRows: proj.matchedDataRows,
            palette: currentPalette,
            onDrilldownAction: { [weak self] action in
                self?.handleStatsDrilldownAction(action, tableID: tid)
            }
        )
        presentSheet(vc, title: "表格统计", on: window)
    }

    func openViewsManagerSheet() {
        guard let window = hostWindow else { return }
        let tid = activeTableID
        controller.ensureWorkbenchLoaded(for: tid)
        let schema = controller.currentTableSchema(for: tid)
        let items = controller.workbenchController.viewSpaceItems(for: tid)
        let customItems = items.filter { !$0.metadata.isBuiltin }
        let activeViewID = controller.workbenchController.activeViewID(for: tid)
        let currentState = controller.activeWorkbenchState(for: tid)

        var uuidToViewID: [UUID: ViewID] = [:]
        var savedViews: [TableSavedView] = []
        var activeUUID: UUID?
        for item in customItems {
            let uuid = UUID()
            uuidToViewID[uuid] = item.id
            if item.id == activeViewID { activeUUID = uuid }
            savedViews.append(makeSavedView(uuid: uuid, from: item, schema: schema, tableStyle: currentState.tableStyle, widthMode: currentState.widthMode))
        }
        let vc = TableViewsManagerSheetController(
            views: savedViews,
            activeViewID: activeUUID,
            palette: currentPalette,
            onSelectView: { [weak self] selected in
                guard let self else { return }
                if let selected, let vid = uuidToViewID[selected.id] {
                    self.controller.selectWorkbenchView(tableID: tid, viewID: vid)
                } else if let defaultID = items.first(where: { $0.metadata.isBuiltin })?.id ?? items.first?.id {
                    self.controller.selectWorkbenchView(tableID: tid, viewID: defaultID)
                } else {
                    self.controller.clearActiveWorkbenchQuery()
                }
            },
            onCreateView: { [weak self] name in
                let uuid = UUID()
                let liveState = self?.controller.activeWorkbenchState(for: tid) ?? currentState
                if let created = self?.controller.saveCustomViewFromCurrentState(tableID: tid, name: name) {
                    uuidToViewID[uuid] = created.id
                    return Self.makeSavedView(uuid: uuid, from: created, schema: schema, tableStyle: liveState.tableStyle, widthMode: liveState.widthMode)
                }
                return TableSavedView(
                    id: uuid, name: name, searchQuery: "", filterRules: [],
                    hiddenColumnIDs: [], groupByColumnID: nil, sortColumnID: nil,
                    sortAscending: true, columnSummaries: [:], tableStyle: liveState.tableStyle, widthMode: liveState.widthMode
                )
            },
            onDeleteView: { [weak self] uuid in
                guard let self, let vid = uuidToViewID[uuid] else { return }
                _ = self.controller.deleteCustomViewSafe(tableID: tid, viewID: vid)
            }
        )
        presentSheet(vc, title: "视图管理", on: window)
    }

    private func makeSavedView(
        uuid: UUID, from item: ViewSpaceItem, schema: TableSchema,
        tableStyle: TableVisualStyle = .grid, widthMode: TableWidthMode = .fitWindow
    ) -> TableSavedView {
        Self.makeSavedView(uuid: uuid, from: item, schema: schema, tableStyle: tableStyle, widthMode: widthMode)
    }

    private static func makeSavedView(
        uuid: UUID, from item: ViewSpaceItem, schema: TableSchema,
        tableStyle: TableVisualStyle = .grid, widthMode: TableWidthMode = .fitWindow
    ) -> TableSavedView {
        let visibleSet = Set(item.config.visibleColumnIDs)
        let hiddenIDs = visibleSet.isEmpty ? Set<ColumnID>() : Set(schema.columns.map(\.id)).subtracting(visibleSet)
        return TableSavedView(
            id: uuid,
            name: item.name,
            viewMode: .grid,
            searchQuery: "",
            filterRules: [],
            hiddenColumnIDs: hiddenIDs,
            groupByColumnID: item.config.groupByColumnID,
            sortColumnID: item.config.sorts.first?.columnID,
            sortAscending: item.config.sorts.first?.direction != .descending,
            columnSummaries: [:],
            tableStyle: tableStyle,
            widthMode: widthMode,
            multiSorts: item.config.sorts,
            businessType: item.businessType,
            isDefault: item.isDefault,
            columnOrder: item.config.columnOrder
        )
    }

    private func presentSheet(_ vc: NSViewController, title: String, on window: NSWindow) {
        let sheet = NSWindow(contentViewController: vc)
        sheet.title = title
        sheet.styleMask = [.titled, .closable]
        window.beginSheet(sheet)
    }
}
#endif
