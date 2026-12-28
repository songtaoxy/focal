#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Contacts sub-table (`tbl_contacts`) store caching, CRUD, rename-sync, and task return-stack helpers.
@MainActor
extension FocalMacMTableSessionController {
    var contactsList: [(id: RowID, rawCells: [ColumnID: String?])] { contactsBaseRows }
    var currentReturnTarget: FocalTaskReturnTarget? { returnStack.last }

    var activeContactsCount: Int {
        contactsBaseRows.filter {
            trimmed($0.rawCells[FocalMTableColumns.contactStatus] ?? nil)?.lowercased() != "inactive"
        }.count
    }

    func switchTab(_ tab: FocalMacSheetTab) {
        guard activeTab != tab else { return }
        activeTab = tab
        if tab == .contacts, contactsStore == nil, activeVaultRootURL != nil {
            Task { await ensureContactsLoaded() }
        }
    }

    func ensureContactsLoaded() async {
        if contactsStore != nil {
            await reloadContactsStore()
        } else if let vaultURL = activeVaultRootURL {
            await loadContactsStore(vaultRootURL: vaultURL)
        }
    }

    func loadContactsStore(vaultRootURL: URL, forceReopen: Bool = false) async {
        if !forceReopen, contactsStore != nil {
            await reloadContactsStore()
            return
        }
        let pkgURL = vaultRootURL.standardizedFileURL
            .appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
        do {
            var catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            var entry = catalog.entry(id: FocalMTableIdentifiers.contactsTableID)
            if entry == nil {
                _ = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: pkgURL)
                catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
                entry = catalog.entry(id: FocalMTableIdentifiers.contactsTableID)
            }
            guard let contactsEntry = entry else {
                errorMessage = "打开 tbl_contacts 失败：focal.mtable 缺少通讯录子表"
                return
            }
            let tableURL = try PackageMultiTableStore.tableURL(for: contactsEntry, in: pkgURL)
            contactsStore = try PackageStore.open(at: tableURL)
            await reloadContactsStore()
        } catch {
            errorMessage = "打开通讯录失败：\(error.localizedDescription)"
        }
    }

    func reloadContactsStore() async {
        guard let store = contactsStore else { return }
        let snap = await store.snapshot
        applyContactsSnapshot(snap, rows: LegacyPackageReader.snapshotRows(snap), sourceRevision: snap.token.revision)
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
        if contactsStore == nil { await ensureContactsLoaded() }
        guard let store = contactsStore else { return nil }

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
        if contactsStore == nil { await ensureContactsLoaded() }
        guard let store = contactsStore,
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
        if contactsStore == nil { await ensureContactsLoaded() }
        guard let store = contactsStore else { return }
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
        if activeTab == .tasks, let srcRowID = selectedRowID {
            let target = FocalTaskReturnTarget(
                mode: mode, rowID: srcRowID, columnID: sourceColumnID ?? selectedColumnID,
                taskTitle: rawValue(rowID: srcRowID, columnID: FocalMTableColumns.title)
            )
            if returnStack.last != target { returnStack.append(target) }
        }
        activeTab = .contacts
        let targetRowID = rowID ?? contactsSelectedRowID ?? contactsBaseRows.first?.id
        contactsSelectedRowID = targetRowID
        if let targetRowID {
            requestReveal(tab: .contacts, rowID: targetRowID, columnID: FocalMTableColumns.contactName)
        }
        if contactsStore == nil, activeVaultRootURL != nil {
            Task {
                await ensureContactsLoaded()
                if let resolved = rowID ?? self.contactsBaseRows.first?.id, self.activeTab == .contacts {
                    self.contactsSelectedRowID = resolved
                    self.requestReveal(tab: .contacts, rowID: resolved, columnID: FocalMTableColumns.contactName)
                }
            }
        }
    }

    func jumpToContact(matching token: String?, from sourceColumnID: ColumnID? = nil) {
        let matched = FocalContactReferenceCodec.matchContactRow(for: token, in: contactsBaseRows)
        jumpToContact(rowID: matched?.id, from: sourceColumnID)
    }

    func returnToSourceTask() {
        guard let target = returnStack.popLast() else { activeTab = .tasks; return }
        activeTab = .tasks
        if mode != target.mode { switchMode(target.mode) }
        selectedRowID = target.rowID
        selectedColumnID = target.columnID
        requestReveal(tab: .tasks, rowID: target.rowID, columnID: target.columnID)
        bumpTaskRenderRevision()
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
