#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableWorkbench

/// View-scoped column ordering and custom-view write-back helpers on `FocalMacMTableSessionController`.
@MainActor
extension FocalMacMTableSessionController {
    func setColumnsVisibilityAndOrder(
        hiddenIDs: Set<ColumnID>,
        columnOrder: [ColumnID],
        for tableID: String
    ) {
        let business = currentTableSchema(for: tableID).businessColumns
        let normalizedOrder = WorkspaceColumnOrderSupport.normalizedOverride(
            columnOrder,
            forBusinessColumns: business
        )
        let normalizedHidden = hiddenIDs.filter { !SystemColumnKind.isSystemColumnID($0) }
        workbenchController.updateWorkbenchState(for: tableID) { state in
            state.hiddenColumnIDs = normalizedHidden
            state.columnOrder = normalizedOrder
        }
        persistActiveCustomViewState(tableID: tableID)
        lastSyncNote = normalizedOrder.isEmpty ? "已更新字段可见性" : "已更新字段顺序与可见性"
        notifyWorkbenchChanged(for: tableID)
    }

    func moveColumn(
        tableID: String,
        columnID: ColumnID,
        offset: Int,
        visibleColumnIDs: [ColumnID]
    ) {
        guard !SystemColumnKind.isSystemColumnID(columnID), offset != 0 else { return }
        let bizVisible = visibleColumnIDs.filter { !SystemColumnKind.isSystemColumnID($0) }
        guard let visibleIdx = bizVisible.firstIndex(of: columnID) else { return }
        let targetVisibleIdx = max(0, min(bizVisible.count - 1, visibleIdx + offset))
        guard targetVisibleIdx != visibleIdx else { return }
        moveColumn(
            tableID: tableID,
            columnID: columnID,
            toVisibleIndex: targetVisibleIdx,
            visibleColumnIDs: visibleColumnIDs
        )
    }

    func moveColumn(
        tableID: String,
        columnID: ColumnID,
        toVisibleIndex: Int,
        visibleColumnIDs: [ColumnID]
    ) {
        guard !SystemColumnKind.isSystemColumnID(columnID),
              visibleColumnIDs.indices.contains(toVisibleIndex) else { return }
        let targetColID = visibleColumnIDs[toVisibleIndex]
        guard targetColID != columnID, !SystemColumnKind.isSystemColumnID(targetColID) else { return }
        let business = currentTableSchema(for: tableID).businessColumns
        let state = workbenchController.workbenchState(for: tableID)
        let resolved = WorkspaceColumnOrderSupport.resolvedOrder(
            columnOrder: state.columnOrder,
            columns: business
        )
        guard let targetFullIdx = resolved.firstIndex(of: targetColID) else { return }
        let nextOrder = WorkspaceColumnOrderSupport.movingColumn(
            columnID,
            toIndex: targetFullIdx,
            in: business,
            currentOrder: resolved
        )
        let normalized = WorkspaceColumnOrderSupport.normalizedOverride(nextOrder, forBusinessColumns: business)
        workbenchController.updateWorkbenchState(for: tableID) { st in
            st.columnOrder = normalized
        }
        persistActiveCustomViewState(tableID: tableID)
        let colName = business.first(where: { $0.id == columnID })?.name ?? columnID.rawValue
        lastSyncNote = "已移动字段「\(colName)」"
        notifyWorkbenchChanged(for: tableID)
    }

    func persistActiveCustomViewState(tableID: String) {
        let schema = currentTableSchema(for: tableID)
        workbenchController.syncActiveCustomViewFromState(tableID: tableID, schema: schema)
        try? workbenchController.saveTable(tableID: tableID)
    }
}

extension FocalMacWorkbenchStateController {
    /// Writes the current workbench state (`columnOrder`, `hiddenColumnIDs`, sorts, grouping)
    /// back into the active custom `ViewSpaceItem` so `saveTable` actually persists edits.
    func syncActiveCustomViewFromState(tableID: String, schema: TableSchema) {
        guard let existing = activeViewItem(for: tableID), !existing.metadata.isBuiltin else { return }
        let updated = workbenchState(for: tableID).toViewSpaceItem(
            id: existing.id,
            datasetID: existing.config.datasetID,
            schema: schema,
            name: existing.name,
            businessType: existing.metadata.businessType,
            isDefault: existing.metadata.isDefault,
            viewDescription: existing.metadata.viewDescription,
            revision: existing.metadata.revision + 1
        )
        replaceViewSpaceItem(updated, for: tableID)
    }
}
#endif
