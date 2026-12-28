#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Dynamic multi-sheet catalog management (`focal.mtable/tables.json`), `[tableID: PackageStore]`
/// caching, sheet CRUD, and per-table snapshot loading.
@MainActor
extension FocalMacMTableSessionController {
    var activePackageURL: URL? {
        activeVaultRootURL?.standardizedFileURL.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
    }

    var activeSheetDescriptor: FocalSheetDescriptor? { sheets.first(where: { $0.id == activeTableID }) }
    var activeSheetSnapshot: DatasetSnapshot? { snapshot(for: activeTableID) }
    func sheetDescriptor(for tableID: String) -> FocalSheetDescriptor? { sheets.first(where: { $0.id == tableID }) }
    func sheetState(for tableID: String) -> FocalSheetState? { sheetStates[tableID] }

    func tableTitle(for tableID: String) -> String {
        if let title = sheetDescriptor(for: tableID)?.title, !title.isEmpty { return title }
        switch FocalSheetKind.resolve(tableID: tableID) {
        case .tasks: return "任务"
        case .contacts: return "通讯录"
        case .generic: return tableID
        }
    }

    func tableStore(for tableID: String) -> PackageStore? {
        tableStores[tableID]
    }

    func snapshot(for tableID: String) -> DatasetSnapshot? {
        if tableID == FocalMTableIdentifiers.primaryTableID { return sheetStates[tableID]?.snapshot ?? renderedSnapshot }
        if tableID == FocalMTableIdentifiers.contactsTableID { return sheetStates[tableID]?.snapshot ?? contactsSnapshot }
        return sheetStates[tableID]?.snapshot
    }

    func rows(for tableID: String) -> [(id: RowID, rawCells: [ColumnID: String?])] {
        if let state = sheetStates[tableID] { return state.rows }
        if tableID == FocalMTableIdentifiers.primaryTableID { return baseRows }
        return tableID == FocalMTableIdentifiers.contactsTableID ? contactsBaseRows : []
    }

    func loadSheetCatalog(vaultRootURL: URL, forceReopen: Bool = false) async {
        let pkgURL = vaultRootURL.standardizedFileURL
            .appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
        do {
            var catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            if catalog.entry(id: FocalMTableIdentifiers.contactsTableID) == nil {
                _ = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: pkgURL)
                catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            }
            applyLoadedCatalog(catalog)
            if forceReopen { tableStores.removeAll(keepingCapacity: true) }
            let validIDs = Set(catalog.tables.map(\.id))
            tableStores = tableStores.filter { validIDs.contains($0.key) }
            sheetStates = sheetStates.filter { validIDs.contains($0.key) }
            for entry in catalog.tables {
                if let store = await openOrReuseStore(for: entry, in: pkgURL, forceReopen: forceReopen) {
                    tableStores[entry.id] = store
                    await reloadTable(tableID: entry.id, store: store)
                }
            }
            if !validIDs.contains(activeTableID) {
                let fallbackID = validIDs.contains(catalog.activeTableID)
                    ? catalog.activeTableID
                    : (catalog.tables.first?.id ?? FocalMTableIdentifiers.primaryTableID)
                activeTableID = fallbackID
                syncLegacyActiveTab(for: fallbackID)
            }
            sheetRenderRevision &+= 1
        } catch {
            errorMessage = "加载数据表目录失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func ensureTableLoaded(tableID: String, forceReopen: Bool = false) async -> PackageStore? {
        if !forceReopen, let cached = tableStore(for: tableID) {
            await reloadTable(tableID: tableID, store: cached)
            return cached
        }
        guard let pkgURL = activePackageURL else { return nil }
        do {
            var catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            if catalog.entry(id: tableID) == nil, tableID == FocalMTableIdentifiers.contactsTableID {
                _ = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: pkgURL)
                catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            }
            applyLoadedCatalog(catalog)
            guard let entry = catalog.entry(id: tableID) else {
                errorMessage = "打开数据表失败：focal.mtable 缺少 \(tableID)"
                return nil
            }
            guard let store = await openOrReuseStore(for: entry, in: pkgURL, forceReopen: forceReopen) else { return nil }
            tableStores[tableID] = store
            await reloadTable(tableID: tableID, store: store)
            return store
        } catch {
            errorMessage = "打开数据表 \(tableID) 失败：\(error.localizedDescription)"
            return nil
        }
    }

    func reloadTable(tableID: String) async {
        guard let store = tableStore(for: tableID) else { return }
        await reloadTable(tableID: tableID, store: store)
    }

    func reloadTable(tableID: String, store: PackageStore) async {
        let snap = await store.snapshot
        let tableRows = LegacyPackageReader.snapshotRows(snap)
        let prev = sheetStates[tableID]
        sheetStates[tableID] = FocalSheetState(
            snapshot: snap, rows: tableRows, sourceRevision: snap.token.revision,
            renderRevision: (prev?.renderRevision ?? 0) &+ 1,
            selectedRowID: prev?.selectedRowID, selectedColumnID: prev?.selectedColumnID
        )
        syncDescriptorSummary(tableID: tableID, snapshot: snap)
        if tableID == FocalMTableIdentifiers.primaryTableID {
            baseRows = tableRows; sourceRevision = snap.token.revision; rebuildProjection()
        } else if tableID == FocalMTableIdentifiers.contactsTableID {
            applyContactsSnapshot(snap, rows: tableRows, sourceRevision: snap.token.revision)
        }
        sheetRenderRevision &+= 1
    }

    func switchSheet(to tableID: String, persistActiveTable: Bool = true) {
        if let catalog = sheetCatalog, catalog.entry(id: tableID) == nil { return }
        let changed = (activeTableID != tableID)
        activeTableID = tableID
        syncLegacyActiveTab(for: tableID)
        if persistActiveTable, changed, let pkgURL = activePackageURL, sheetCatalog != nil {
            let catalogURL = pkgURL.appendingPathComponent(PackageMultiTableCatalog.fileName)
            if FileManager.default.fileExists(atPath: catalogURL.path) {
                try? PackageMultiTableStore.setActiveTable(tableID: tableID, in: pkgURL)
                sheetCatalog?.activeTableID = tableID
            }
        }
        if tableStore(for: tableID) == nil, activeVaultRootURL != nil {
            Task { [weak self] in _ = await self?.ensureTableLoaded(tableID: tableID) }
        }
        if changed { sheetRenderRevision &+= 1 }
    }

    @discardableResult
    func createSheet(
        title: String, tableID: String? = nil, schema: TableSchema? = nil,
        rows: [(id: RowID, rawCells: [ColumnID: String?])] = [],
        views: [TableViewConfig] = [], switchToNew: Bool = true
    ) async -> FocalSheetDescriptor? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, let pkgURL = activePackageURL else { return nil }
        let datasetID = DatasetID("ds_\(UUID().uuidString.prefix(8).lowercased())")
        let targetSchema = schema ?? FocalSheetCatalogDefaults.blankSchema()
        let targetViews = views.isEmpty ? FocalSheetCatalogDefaults.defaultViews(datasetID: datasetID, schema: targetSchema) : views
        do {
            let entry = try PackageMultiTableStore.addTable(
                title: trimmedTitle, tableID: tableID, datasetID: datasetID,
                schema: targetSchema, rows: rows, views: targetViews, to: pkgURL
            )
            applyLoadedCatalog(try PackageMultiTableStore.loadCatalog(at: pkgURL))
            if let store = await openOrReuseStore(for: entry, in: pkgURL, forceReopen: true) {
                tableStores[entry.id] = store
                await reloadTable(tableID: entry.id, store: store)
            }
            if switchToNew { switchSheet(to: entry.id) }
            sheetRenderRevision &+= 1
            lastSyncNote = "已新建数据表：\(entry.title)"
            return sheetDescriptor(for: entry.id)
        } catch {
            errorMessage = "新建数据表失败：\(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func renameSheet(tableID: String, to newTitle: String) async -> Bool {
        let trimmedTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, let pkgURL = activePackageURL else { return false }
        do {
            _ = try PackageMultiTableStore.renameTable(tableID: tableID, to: trimmedTitle, in: pkgURL)
            applyLoadedCatalog(try PackageMultiTableStore.loadCatalog(at: pkgURL))
            sheetRenderRevision &+= 1
            lastSyncNote = "已重命名数据表：\(trimmedTitle)"
            return true
        } catch {
            errorMessage = "重命名数据表失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func deleteSheet(tableID: String) async -> Bool {
        guard let pkgURL = activePackageURL else { return false }
        if let desc = sheetDescriptor(for: tableID), desc.isPrimary { errorMessage = "不能删除主表"; return false }
        do {
            try PackageMultiTableStore.deleteTable(tableID: tableID, in: pkgURL)
            tableStores.removeValue(forKey: tableID); sheetStates.removeValue(forKey: tableID)
            returnStack.removeAll(where: { $0.tableID == tableID })
            if tableID == FocalMTableIdentifiers.contactsTableID { clearContactsMirror() }
            let catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
            applyLoadedCatalog(catalog)
            if activeTableID == tableID {
                let nextID = catalog.tables.contains(where: { $0.id == catalog.activeTableID })
                    ? catalog.activeTableID : (catalog.tables.first?.id ?? FocalMTableIdentifiers.primaryTableID)
                switchSheet(to: nextID, persistActiveTable: false)
            }
            sheetRenderRevision &+= 1
            lastSyncNote = "已删除数据表"
            return true
        } catch {
            errorMessage = "删除数据表失败：\(error.localizedDescription)"
            return false
        }
    }

    func resetSheetCatalogState() {
        sheetCatalog = nil; sheets = []; tableStores = [:]; sheetStates = [:]
        activeTableID = FocalMTableIdentifiers.primaryTableID
        returnStack = []; pendingSheetRevealTarget = nil; pendingRevealTarget = nil
        resetContactsState(); sheetRenderRevision &+= 1
    }

    func recordPrimarySheetState(
        snapshot: DatasetSnapshot, rows: [(id: RowID, rawCells: [ColumnID: String?])], sourceRevision: UInt64
    ) {
        let prev = sheetStates[FocalMTableIdentifiers.primaryTableID]
        sheetStates[FocalMTableIdentifiers.primaryTableID] = FocalSheetState(
            snapshot: snapshot, rows: rows, sourceRevision: sourceRevision,
            renderRevision: (prev?.renderRevision ?? 0) &+ 1,
            selectedRowID: selectedRowID ?? prev?.selectedRowID,
            selectedColumnID: selectedColumnID ?? prev?.selectedColumnID
        )
        syncDescriptorSummary(tableID: FocalMTableIdentifiers.primaryTableID, snapshot: snapshot)
    }

    private func openOrReuseStore(for entry: PackageTableEntry, in pkgURL: URL, forceReopen: Bool) async -> PackageStore? {
        if entry.id == FocalMTableIdentifiers.primaryTableID, let coord = syncCoordinator { return await coord.store }
        if !forceReopen, let cached = tableStores[entry.id] { return cached }
        do {
            return try PackageStore.open(at: try PackageMultiTableStore.tableURL(for: entry, in: pkgURL))
        } catch {
            errorMessage = "打开数据表『\(entry.title)』失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func applyLoadedCatalog(_ catalog: PackageMultiTableCatalog) {
        sheetCatalog = catalog; sheets = catalog.tables.map(FocalSheetDescriptor.init(entry:))
    }

    private func syncDescriptorSummary(tableID: String, snapshot: DatasetSnapshot) {
        guard let idx = sheets.firstIndex(where: { $0.id == tableID }) else { return }
        sheets[idx].rowCount = snapshot.rowCount; sheets[idx].columnCount = snapshot.schema.columns.count
        sheets[idx].revision = snapshot.token.revision
        sheets[idx].columnsSummary = snapshot.schema.columns.map(PackageTableColumnSummary.init(from:))
    }

    private func syncLegacyActiveTab(for tableID: String) {
        activeTab = (tableID == FocalMTableIdentifiers.contactsTableID) ? .contacts : .tasks
    }
}
#endif
