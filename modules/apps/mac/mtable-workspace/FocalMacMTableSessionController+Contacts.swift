#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Contacts sub-table (`tbl_contacts`) store caching, CRUD, rename-sync, and task return-stack helpers.
@MainActor
extension FocalMacMTableSessionController {
    var contactsList: [(id: RowID, rawCells: [ColumnID: String?])] { contactsBaseRows }
    var currentReturnTarget: FocalSheetReturnTarget? { returnStack.last }

    var activeContactsCount: Int {
        contactsBaseRows.filter {
            trimmed($0.rawCells[FocalMTableColumns.contactStatus] ?? nil)?.lowercased() != "inactive"
        }.count
    }

    func switchTab(_ tab: FocalMacSheetTab) {
        let targetTableID = (tab == .contacts) ? FocalMTableIdentifiers.contactsTableID : FocalMTableIdentifiers.primaryTableID
        switchSheet(to: targetTableID)
    }

    func ensureContactsLoaded() async {
        _ = await ensureTableLoaded(tableID: FocalMTableIdentifiers.contactsTableID)
    }

    func loadContactsStore(vaultRootURL: URL, forceReopen: Bool = false) async {
        await loadSheetCatalog(vaultRootURL: vaultRootURL, forceReopen: forceReopen)
    }

    func reloadContactsStore() async {
        await reloadTable(tableID: FocalMTableIdentifiers.contactsTableID)
    }

    func contactValue(rowID: RowID, columnID: ColumnID) -> String {
        (contactsBaseRows.first(where: { $0.id == rowID })?.rawCells[columnID] ?? nil) ?? ""
    }

    @discardableResult
    func insertContact(
        name: String, handle: String? = nil, role: String? = nil, dept: String? = nil,
        phone: String? = nil, email: String? = nil, remark: String? = nil
    ) async -> RowID? {
        guard let trimmedName = trimmed(name) else { return nil }
        guard let store = await ensureTableLoaded(tableID: FocalMTableIdentifiers.contactsTableID) else { return nil }

        let uid = UniqueIDGenerator.shared.nextID(prefix: "PER")
        let rowID = RowID(uid)
        var cells: [ColumnID: String?] = [
            FocalMTableColumns.contactUID: uid,
            FocalMTableColumns.contactName: trimmedName,
            FocalMTableColumns.contactStatus: "active"
        ]
        for (col, val) in [
            (FocalMTableColumns.contactHandle, handle), (FocalMTableColumns.contactRole, role),
            (FocalMTableColumns.contactDept, dept), (FocalMTableColumns.contactPhone, phone),
            (FocalMTableColumns.contactEmail, email), (FocalMTableColumns.contactRemark, remark)
        ] {
            if let clean = trimmed(val) { cells[col] = clean }
        }
        do {
            _ = try await store.appendAndCommit(operation: .insertRow(rowID: rowID, rawCells: cells, atIndex: nil))
            await reloadContactsStore()
            contactsSelectedRowID = rowID
            lastSyncNote = "已新增联系人：\(trimmedName)"
            return rowID
        } catch {
            errorMessage = "新增联系人失败：\(error.localizedDescription)"
            return nil
        }
    }

    func setContactCellValue(rowID: RowID, columnID: ColumnID, value: String?) async {
        guard let store = await ensureTableLoaded(tableID: FocalMTableIdentifiers.contactsTableID),
              let existing = contactsBaseRows.first(where: { $0.id == rowID }) else { return }
        let nextValue = trimmed(value)
        guard trimmed(existing.rawCells[columnID] ?? nil) != nextValue else { return }

        let contactUID = trimmed(existing.rawCells[FocalMTableColumns.contactUID] ?? nil) ?? ""
        let prevName = trimmed(existing.rawCells[FocalMTableColumns.contactName] ?? nil) ?? ""
        let prevNameUnique = !prevName.isEmpty && contactsBaseRows.filter {
            trimmed($0.rawCells[FocalMTableColumns.contactName] ?? nil) == prevName
        }.count == 1

        do {
            _ = try await store.appendAndCommit(operation: .updateCell(rowID: rowID, columnID: columnID, rawValue: nextValue))
            await reloadContactsStore()
            if columnID == FocalMTableColumns.contactName
                || (columnID == FocalMTableColumns.contactHandle && prevName.isEmpty),
               let updatedRow = contactsBaseRows.first(where: { $0.id == rowID }) {
                let displayName = FocalContactReferenceCodec.contactDisplayName(for: updatedRow)
                let refreshed = await refreshTaskPeopleReferences(
                    contactRowID: rowID, contactUID: contactUID,
                    previousUniqueName: prevNameUnique ? prevName : nil, updatedName: displayName
                )
                lastSyncNote = refreshed > 0
                    ? "已更新联系人并同步刷新 \(refreshed) 条任务引用"
                    : "已更新联系人：\(displayName)"
            }
        } catch {
            errorMessage = "更新联系人失败：\(error.localizedDescription)"
        }
    }

    func deleteContact(rowID: RowID) async {
        guard let store = await ensureTableLoaded(tableID: FocalMTableIdentifiers.contactsTableID) else { return }
        do {
            _ = try await store.appendAndCommit(operation: .deleteRow(rowID: rowID))
            await reloadContactsStore()
            if contactsSelectedRowID == rowID { contactsSelectedRowID = contactsBaseRows.first?.id }
            lastSyncNote = "已删除联系人"
        } catch {
            errorMessage = "删除联系人失败：\(error.localizedDescription)"
        }
    }

    func jumpToContact(rowID: RowID?, from sourceColumnID: ColumnID? = nil) {
        jumpToSheet(
            tableID: FocalMTableIdentifiers.contactsTableID,
            rowID: rowID,
            columnID: FocalMTableColumns.contactName,
            fromColumnID: sourceColumnID
        )
    }

    func jumpToContact(matching token: String?, from sourceColumnID: ColumnID? = nil) {
        let matched = FocalContactReferenceCodec.matchContactRow(for: token, in: contactsBaseRows)
        jumpToContact(rowID: matched?.id, from: sourceColumnID)
    }

    func returnToSourceTask() {
        returnToPreviousSheet()
    }

    private func refreshTaskPeopleReferences(
        contactRowID: RowID, contactUID: String, previousUniqueName: String?, updatedName: String
    ) async -> Int {
        guard let coord = syncCoordinator else { return 0 }
        let ids = Set([contactRowID.rawValue, contactUID].filter { !$0.isEmpty })
        var updatedRows = 0
        for taskRow in baseRows {
            var updates: [ColumnID: String?] = [:]
            for colID in FocalMTableColumns.peopleSingleColumns {
                guard let raw = trimmed(taskRow.rawCells[colID] ?? nil) else { continue }
                if let next = rewriteContactToken(raw, ids: ids, rowID: contactRowID, updatedName: updatedName, previousUniqueName: nil),
                   next != raw {
                    updates[colID] = next
                }
            }
            for colID in FocalMTableColumns.peopleMultiColumns {
                guard let raw = trimmed(taskRow.rawCells[colID] ?? nil) else { continue }
                let tokens = FocalContactReferenceCodec.decodeList(raw)
                var changed = false
                let mapped = tokens.map { token -> String in
                    guard let next = rewriteContactToken(token, ids: ids, rowID: contactRowID, updatedName: updatedName, previousUniqueName: previousUniqueName) else {
                        return token
                    }
                    changed = changed || (next != token)
                    return next
                }
                if changed { updates[colID] = FocalContactReferenceCodec.encodeList(mapped) }
            }
            guard !updates.isEmpty else { continue }
            do {
                _ = try await coord.applyMTableEdit(rowID: taskRow.id, updates: updates, writeBackImmediately: true)
                updatedRows += 1
            } catch {
                errorMessage = "同步刷新任务人员引用失败：\(error.localizedDescription)"
            }
        }
        if updatedRows > 0 { await reloadFromStore(coord) }
        return updatedRows
    }

    private func rewriteContactToken(
        _ token: String, ids: Set<String>, rowID: RowID, updatedName: String, previousUniqueName: String?
    ) -> String? {
        if let target = FocalContactReferenceCodec.decode(token), ids.contains(target.objectID) {
            return FocalContactReferenceCodec.encode(
                FocalContactReferenceCodec.makeTarget(rowID: rowID, name: updatedName, workspaceID: target.workspaceID)
            )
        }
        if ids.contains(token) {
            return FocalContactReferenceCodec.encode(FocalContactReferenceCodec.makeTarget(rowID: rowID, name: updatedName))
        }
        if let previousUniqueName, token == previousUniqueName, token != updatedName {
            return updatedName
        }
        return nil
    }

    private func trimmed(_ value: String?) -> String? {
        guard let t = value?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
#endif
