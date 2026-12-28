#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench

/// Workbench state, projection routing, and view persistence bridging
/// `FocalMacWorkbenchStateController` with each sheet's `PackageStore`.
@MainActor
extension FocalMacMTableSessionController {
    struct ActiveSheetProjection {
        let snapshot: DatasetSnapshot
        let hierarchyContext: HierarchyTreeRenderContext
        let groupHeadersByRowIndex: [Int: GridGroupHeaderInfo]
        let totalRows: Int
        let matchedRows: Int
        let visibleColumns: Int
        let totalColumns: Int
    }

    func activeWorkbenchState(for tableID: String? = nil) -> TableWorkbenchState {
        workbenchController.workbenchState(for: tableID ?? activeTableID)
    }

    func currentTableSchema(for tableID: String? = nil) -> TableSchema {
        let tid = tableID ?? activeTableID
        if tid == FocalMTableIdentifiers.primaryTableID { return FocalMTableSchemaBootstrap.tasksSchema }
        if tid == FocalMTableIdentifiers.contactsTableID {
            return sheetStates[tid]?.snapshot.schema ?? FocalMTableSchemaBootstrap.contactsSchema
        }
        return sheetStates[tid]?.snapshot.schema ?? FocalSheetCatalogDefaults.blankSchema()
    }

    func currentDatasetID(for tableID: String? = nil) -> DatasetID {
        let tid = tableID ?? activeTableID
        if tid == FocalMTableIdentifiers.primaryTableID { return FocalMTableIdentifiers.tasksDatasetID }
        if tid == FocalMTableIdentifiers.contactsTableID { return FocalMTableIdentifiers.contactsDatasetID }
        return sheetStates[tid]?.snapshot.base.datasetID ?? DatasetID("ds_\(tid)")
    }

    func ensureWorkbenchLoaded(for tableID: String) {
        if workbenchController.viewSpaceItems(for: tableID).isEmpty {
            let schema = currentTableSchema(for: tableID)
            let rel = sheetCatalog?.entry(id: tableID)?.relativePath
            workbenchController.loadTable(
                tableID: tableID,
                datasetID: currentDatasetID(for: tableID),
                schema: schema,
                relativePath: rel
            )
        }
    }

    func projectActiveSheet(
        tableID: String,
        baseSnapshot: DatasetSnapshot,
        baseHierarchy: HierarchyTreeRenderContext,
        isTasksSheet: Bool
    ) -> ActiveSheetProjection {
        let fullSchema = currentTableSchema(for: tableID)
        let totalCols = fullSchema.columns.count
        let state = workbenchController.workbenchState(for: tableID)
        if isTasksSheet {
            let totalRows = baseRows.count
            let hasFilter = !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !state.filterRules.isEmpty || sidebarFilterContext.isActive
            let matchedRows = hasFilter ? baseSnapshot.rowCount - groupHeadersByRowIndex.count : totalRows
            return ActiveSheetProjection(
                snapshot: baseSnapshot,
                hierarchyContext: baseHierarchy,
                groupHeadersByRowIndex: groupHeadersByRowIndex,
                totalRows: totalRows,
                matchedRows: max(0, min(totalRows, matchedRows)),
                visibleColumns: baseSnapshot.schema.columns.count,
                totalColumns: max(totalCols, baseSnapshot.schema.columns.count)
            )
        }
        let needsProjection = !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !state.filterRules.isEmpty
            || state.groupByColumnID != nil
            || !state.effectiveMultiSorts.isEmpty
            || !state.hiddenColumnIDs.isEmpty
            || !state.columnOrder.isEmpty
        guard needsProjection else {
            return ActiveSheetProjection(
                snapshot: baseSnapshot,
                hierarchyContext: baseHierarchy,
                groupHeadersByRowIndex: [:],
                totalRows: baseSnapshot.rowCount,
                matchedRows: baseSnapshot.rowCount,
                visibleColumns: baseSnapshot.schema.columns.count,
                totalColumns: max(totalCols, baseSnapshot.schema.columns.count)
            )
        }
        let result = TableWorkbenchProjector.project(rawSnapshot: baseSnapshot, state: state, frozenHeader: false)
        return ActiveSheetProjection(
            snapshot: result.projectedSnapshot,
            hierarchyContext: baseHierarchy,
            groupHeadersByRowIndex: result.groupHeadersByRowIndex,
            totalRows: result.totalDataRows,
            matchedRows: result.matchedDataRows,
            visibleColumns: result.projectedSnapshot.schema.columns.count,
            totalColumns: max(totalCols, baseSnapshot.schema.columns.count)
        )
    }

    func mutateActiveWorkbenchState(persistIfCustom: Bool = false, _ mutate: (inout TableWorkbenchState) -> Void) {
        let tid = activeTableID
        workbenchController.updateWorkbenchState(for: tid, mutate)
        if persistIfCustom { persistActiveCustomViewIfNeeded(tableID: tid) }
        notifyWorkbenchChanged(for: tid)
    }

    func setColumnHidden(tableID: String, columnID: ColumnID, hidden: Bool) {
        let schema = currentTableSchema(for: tableID)
        workbenchController.updateWorkbenchState(for: tableID) { state in
            if hidden {
                let visibleCount = schema.columns.filter { !state.hiddenColumnIDs.contains($0.id) }.count
                if visibleCount > 1 { state.hiddenColumnIDs.insert(columnID) }
            } else {
                state.hiddenColumnIDs.remove(columnID)
            }
        }
        persistActiveCustomViewIfNeeded(tableID: tableID)
        notifyWorkbenchChanged(for: tableID)
    }

    func setHiddenColumns(_ hiddenIDs: Set<ColumnID>, for tableID: String) {
        workbenchController.updateWorkbenchState(for: tableID) { state in
            state.hiddenColumnIDs = hiddenIDs
        }
        persistActiveCustomViewIfNeeded(tableID: tableID)
        notifyWorkbenchChanged(for: tableID)
    }

    func selectWorkbenchView(tableID: String, viewID: ViewID) {
        ensureWorkbenchLoaded(for: tableID)
        if tableID == FocalMTableIdentifiers.primaryTableID {
            selectTasksView(viewID)
            objectWillChange.send()
            return
        }
        let schema = currentTableSchema(for: tableID)
        _ = workbenchController.selectView(tableID: tableID, viewID: viewID, schema: schema, persist: true)
        notifyWorkbenchChanged(for: tableID)
    }

    @discardableResult
    func saveCustomViewFromCurrentState(tableID: String, name: String) -> ViewSpaceItem? {
        ensureWorkbenchLoaded(for: tableID)
        do {
            let item = try workbenchController.saveCustomView(
                tableID: tableID,
                name: name,
                datasetID: currentDatasetID(for: tableID),
                schema: currentTableSchema(for: tableID)
            )
            lastSyncNote = "已保存视图：\(item.name)"
            notifyWorkbenchChanged(for: tableID)
            return item
        } catch {
            errorMessage = "保存视图失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func deleteCustomViewSafe(tableID: String, viewID: ViewID) -> Bool {
        do {
            try workbenchController.deleteCustomView(tableID: tableID, viewID: viewID)
            lastSyncNote = "已删除自定义视图"
            notifyWorkbenchChanged(for: tableID)
            return true
        } catch {
            errorMessage = "删除视图失败：\(error.localizedDescription)"
            return false
        }
    }

    func clearActiveWorkbenchQuery() {
        let tid = activeTableID
        workbenchController.clearQueryState(for: tid)
        notifyWorkbenchChanged(for: tid)
    }

    func exportActiveTableDelimited(tableID: String, delimiter: String) -> String {
        guard let snap = snapshot(for: tableID) else { return "" }
        let state = workbenchController.workbenchState(for: tableID)
        let projected = TableWorkbenchProjector.project(rawSnapshot: snap, state: state, frozenHeader: false).projectedSnapshot
        let cols = projected.schema.columns
        func escape(_ text: String) -> String {
            if text.contains(delimiter) || text.contains("\"") || text.contains("\n") {
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return text
        }
        var lines = [cols.map { escape($0.name) }.joined(separator: delimiter)]
        for rowID in projected.orderedRowIDs {
            lines.append(cols.map { escape(projected.cell(rowID: rowID, columnID: $0.id)?.displayText() ?? "") }.joined(separator: delimiter))
        }
        return lines.joined(separator: "\n")
    }

    func notifyWorkbenchChanged(for tableID: String) {
        if tableID == FocalMTableIdentifiers.primaryTableID {
            rebuildProjection()
        } else {
            sheetRenderRevision &+= 1
        }
        objectWillChange.send()
    }

    private func persistActiveCustomViewIfNeeded(tableID: String) {
        persistActiveCustomViewState(tableID: tableID)
    }
}
#endif
