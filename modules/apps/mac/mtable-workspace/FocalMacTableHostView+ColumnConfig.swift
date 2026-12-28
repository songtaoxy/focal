#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableMacWorkbench
import MTableSurface

/// Column header interactions: single-click sort toggle and right-click
/// `WorkspaceColumnConfigPopover` binding to the active sheet's `PackageStore`.
@MainActor
extension FocalMacTableHostView.Coordinator {
    func handleHeaderSortClick(coord: CellCoordinate, event: NSEvent) -> Bool {
        guard coord.row == 0,
              snapshot.schema.columns.indices.contains(coord.column) else { return false }
        let column = snapshot.schema.columns[coord.column]
        let append = event.modifierFlags.contains(.shift)
        let tableID = currentTableIDForPopover
        controller.mutateActiveWorkbenchState { state in
            state.toggleHeaderSort(columnID: column.id, append: append)
        }
        controller.lastSyncNote = "已按「\(column.name)」排序"
        _ = tableID
        return true
    }

    func presentColumnHeaderConfigPopover(column: ColumnDefinition, screenFrame: CGRect) {
        dismissActiveFieldPopover()
        let tableID = currentTableIDForPopover
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true

        let vc = WorkspaceColumnConfigPopover(
            column: column,
            palette: surfaceView.palette,
            onRename: { [weak self] newName in
                Task { [weak self] in _ = await self?.controller.renameColumn(tableID: tableID, columnID: column.id, to: newName) }
            },
            onChangeType: { [weak self] nextType in
                Task { [weak self] in _ = await self?.controller.changeColumnType(tableID: tableID, columnID: column.id, to: nextType) }
            },
            onUpdateOptions: { [weak self] options in
                Task { [weak self] in _ = await self?.controller.updateColumnOptions(tableID: tableID, columnID: column.id, options: options) }
            },
            onUpdateFormat: { [weak self] key, value in
                Task { [weak self] in _ = await self?.controller.updateColumnAttribute(tableID: tableID, columnID: column.id, key: key, value: value) }
            },
            onQuickAction: { [weak self] action in
                self?.handleColumnQuickAction(action, column: column, tableID: tableID)
            },
            onDismiss: { [weak self, weak popover] in
                popover?.performClose(nil)
                if self?.activeFieldPopover === popover { self?.activeFieldPopover = nil }
            }
        )
        popover.contentViewController = vc
        activeFieldPopover = popover
        let anchor = CGRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: max(24, screenFrame.width),
            height: max(20, screenFrame.height)
        )
        popover.show(relativeTo: anchor, of: surfaceView, preferredEdge: .maxY)
    }

    private func handleColumnQuickAction(_ action: ColumnQuickAction, column: ColumnDefinition, tableID: String) {
        switch action {
        case .sortAscending:
            controller.mutateActiveWorkbenchState { state in
                state.sortColumnID = column.id
                state.sortAscending = true
                state.multiSorts = [SortKey(columnID: column.id, direction: .ascending)]
            }
        case .sortDescending:
            controller.mutateActiveWorkbenchState { state in
                state.sortColumnID = column.id
                state.sortAscending = false
                state.multiSorts = [SortKey(columnID: column.id, direction: .descending)]
            }
        case .groupByColumn:
            controller.mutateActiveWorkbenchState { state in
                state.groupByColumnID = (state.groupByColumnID == column.id) ? nil : column.id
                state.collapsedGroupKeys.removeAll()
                state.currentPage = 0
            }
        case .moveColumnLeft, .moveColumnRight:
            controller.moveColumn(
                tableID: tableID,
                columnID: column.id,
                offset: action == .moveColumnLeft ? -1 : 1,
                visibleColumnIDs: snapshot.schema.columns.map(\.id)
            )
        case .toggleFreezeColumn:
            if column.typeID == .reference {
                presentReferenceColumnConfigDialog(tableID: tableID, column: column)
            } else {
                controller.lastSyncNote = "当前视图已固定前 \(mode.frozenColumnCount) 列"
            }
        case .hideColumn:
            controller.setColumnHidden(tableID: tableID, columnID: column.id, hidden: true)
        }
    }
}
#endif
