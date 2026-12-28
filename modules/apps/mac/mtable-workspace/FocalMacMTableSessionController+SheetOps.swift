#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Generic per-table row/cell CRUD and cross-table jump/return stack helpers.
@MainActor
extension FocalMacMTableSessionController {
    func rawValue(tableID: String, rowID: RowID, columnID: ColumnID) -> String {
        if tableID == FocalMTableIdentifiers.primaryTableID { return rawValue(rowID: rowID, columnID: columnID) }
        return sheetStates[tableID]?.rawValue(rowID: rowID, columnID: columnID) ?? ""
    }

    @discardableResult
    func insertTableRow(tableID: String, rowID: RowID? = nil, rawCells: [ColumnID: String?]) async -> RowID? {
        if tableID == FocalMTableIdentifiers.primaryTableID, let coord = syncCoordinator {
            let title = (rawCells[FocalMTableColumns.title] ?? nil) ?? ""
            guard let id = try? await coord.insertLightweightTodo(title: title, extraCells: rawCells) else { return nil }
            await reloadFromStore(coord)
            selectedRowID = id
            return id
        }
        guard let store = await ensureTableLoaded(tableID: tableID) else { return nil }
        let targetID = rowID ?? RowID(UniqueIDGenerator.shared.nextID(prefix: "ROW"))
        do {
            _ = try await store.appendAndCommit(operation: .insertRow(rowID: targetID, rawCells: rawCells, atIndex: nil))
            await reloadTable(tableID: tableID, store: store)
            syncGraphIndexTable(tableID)
            sheetStates[tableID]?.selectedRowID = targetID
            return targetID
        } catch {
            errorMessage = "新增记录失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func setTableCellValue(tableID: String, rowID: RowID, columnID: ColumnID, value: String?) async -> Bool {
        if tableID == FocalMTableIdentifiers.primaryTableID {
            await setCellValue(rowID: rowID, columnID: columnID, value: value); return errorMessage == nil
        }
        if tableID == FocalMTableIdentifiers.contactsTableID {
            await setContactCellValue(rowID: rowID, columnID: columnID, value: value); return errorMessage == nil
        }
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        do {
            _ = try await store.appendAndCommit(operation: .updateCell(rowID: rowID, columnID: columnID, rawValue: value))
            await reloadTable(tableID: tableID, store: store)
            syncGraphIndexTable(tableID)
            return true
        } catch {
            errorMessage = "更新单元格失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func deleteTableRow(tableID: String, rowID: RowID) async -> Bool {
        if tableID == FocalMTableIdentifiers.contactsTableID {
            await deleteContact(rowID: rowID); return errorMessage == nil
        }
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        do {
            _ = try await store.appendAndCommit(operation: .deleteRow(rowID: rowID))
            await reloadTable(tableID: tableID, store: store)
            syncGraphIndexTable(tableID)
            return true
        } catch {
            errorMessage = "删除记录失败：\(error.localizedDescription)"
            return false
        }
    }

    func jumpToSheet(tableID: String, rowID: RowID?, columnID: ColumnID? = nil, fromColumnID: ColumnID? = nil) {
        if let returnTarget = makeCurrentReturnTarget(fromColumnID: fromColumnID),
           returnTarget.tableID != tableID || returnTarget.rowID != rowID,
           returnStack.last != returnTarget {
            returnStack.append(returnTarget)
        }
        switchSheet(to: tableID)
        let resolvedRow = rowID ?? selectedRowIDForTable(tableID) ?? rows(for: tableID).first?.id
        applySelection(tableID: tableID, rowID: resolvedRow, columnID: columnID)
        if let resolvedRow { requestReveal(tableID: tableID, rowID: resolvedRow, columnID: columnID) }
        if tableStore(for: tableID) == nil, activeVaultRootURL != nil {
            Task { [weak self] in
                guard let self else { return }
                _ = await self.ensureTableLoaded(tableID: tableID)
                guard self.activeTableID == tableID,
                      let loadedRow = rowID ?? self.rows(for: tableID).first?.id else { return }
                self.applySelection(tableID: tableID, rowID: loadedRow, columnID: columnID)
                self.requestReveal(tableID: tableID, rowID: loadedRow, columnID: columnID)
            }
        }
    }

    func returnToPreviousSheet() {
        guard let target = returnStack.popLast() else {
            switchSheet(to: FocalMTableIdentifiers.primaryTableID)
            return
        }
        switchSheet(to: target.tableID)
        if target.tableID == FocalMTableIdentifiers.primaryTableID, let targetMode = target.mode, mode != targetMode {
            switchMode(targetMode)
        }
        applySelection(tableID: target.tableID, rowID: target.rowID, columnID: target.columnID)
        requestReveal(tableID: target.tableID, rowID: target.rowID, columnID: target.columnID)
        if target.tableID == FocalMTableIdentifiers.primaryTableID { bumpTaskRenderRevision() }
        sheetRenderRevision &+= 1
    }

    private func selectedRowIDForTable(_ tableID: String) -> RowID? {
        if tableID == FocalMTableIdentifiers.primaryTableID { return selectedRowID }
        if tableID == FocalMTableIdentifiers.contactsTableID { return contactsSelectedRowID }
        return sheetStates[tableID]?.selectedRowID
    }

    private func applySelection(tableID: String, rowID: RowID?, columnID: ColumnID?) {
        sheetStates[tableID]?.selectedRowID = rowID
        if let columnID { sheetStates[tableID]?.selectedColumnID = columnID }
        if tableID == FocalMTableIdentifiers.primaryTableID {
            selectedRowID = rowID; if let columnID { selectedColumnID = columnID }
        } else if tableID == FocalMTableIdentifiers.contactsTableID {
            contactsSelectedRowID = rowID; if let columnID { contactsSelectedColumnID = columnID }
        }
    }

    private func makeCurrentReturnTarget(fromColumnID: ColumnID?) -> FocalSheetReturnTarget? {
        if activeTableID == FocalMTableIdentifiers.primaryTableID, let srcRowID = selectedRowID {
            return FocalSheetReturnTarget(
                tableID: activeTableID, tableTitle: tableTitle(for: activeTableID), viewID: mode.viewID,
                mode: mode, rowID: srcRowID, columnID: fromColumnID ?? selectedColumnID,
                rowTitle: rawValue(rowID: srcRowID, columnID: FocalMTableColumns.title)
            )
        }
        if activeTableID == FocalMTableIdentifiers.contactsTableID, let srcRowID = contactsSelectedRowID {
            return FocalSheetReturnTarget(
                tableID: activeTableID, tableTitle: tableTitle(for: activeTableID),
                viewID: FocalMTableIdentifiers.contactsGridViewID, mode: nil,
                rowID: srcRowID, columnID: fromColumnID ?? contactsSelectedColumnID,
                rowTitle: contactValue(rowID: srcRowID, columnID: FocalMTableColumns.contactName)
            )
        }
        guard let state = sheetStates[activeTableID], let srcRowID = state.selectedRowID else { return nil }
        return FocalSheetReturnTarget(
            tableID: activeTableID, tableTitle: tableTitle(for: activeTableID),
            viewID: nil, mode: nil, rowID: srcRowID, columnID: fromColumnID ?? state.selectedColumnID,
            rowTitle: state.displayTitle(for: srcRowID)
        )
    }
}
#endif
