#if os(macOS)
import Combine
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableWorkbench

/// Main-actor state controller wrapping `MTableMacWorkbench.TableWorkbenchState` and
/// `MTableWorkbench` `ViewStore` / `ViewSpaceItem` / `PackageViewDocument` persistence per table.
@MainActor
final class FocalMacWorkbenchStateController: ObservableObject {
    static let viewSpaceRelativePath = "views/viewspace.json"
    static let baseViewsRelativePath = "views/grid.json"

    @Published private(set) var statesByTableID: [String: TableWorkbenchState] = [:]
    @Published private(set) var viewStoresByTableID: [String: ViewStore] = [:]
    @Published private(set) var viewSpaceItemsByTableID: [String: [ViewSpaceItem]] = [:]
    @Published private(set) var activeViewIDByTableID: [String: ViewID] = [:]
    @Published private(set) var stateRevision: UInt64 = 0
    @Published var errorMessage: String?

    private var activePackageURL: URL?
    private var tableRelativePaths: [String: String] = [:]
    private var tableDatasetIDs: [String: DatasetID] = [:]

    /// Built-in read-only preset items for the primary `tasks` table (`轻量清单` / `项目工程`).
    static func builtinTasksViewItems() -> [ViewSpaceItem] {
        FocalMTableSchemaBootstrap.taskViewPresets.map { preset in
            let isDefault = (preset.id == FocalMTableIdentifiers.lightListViewID)
            let desc = isDefault ? "内置轻量清单预设视图（精简任务列与层级折叠）" : "内置项目工程预设视图（完整排期、依赖与基线列）"
            return ViewSpaceItem(
                config: MultiViewConfig(from: preset),
                metadata: ViewSpaceMetadata(businessType: ViewSpaceMetadata.builtinBusinessType, viewDescription: desc, isDefault: isDefault, isBuiltin: true, revision: 1)
            )
        }
    }

    static func complexityMode(for viewID: ViewID) -> FocalMacComplexityMode? {
        if viewID == FocalMTableIdentifiers.lightListViewID { return .lightList }
        if viewID == FocalMTableIdentifiers.projectEngineeringViewID { return .projectEng }
        return nil
    }

    private static func syncBuiltinHiddenDefaults(state: inout TableWorkbenchState, for viewID: ViewID, schema: TableSchema) {
        guard let builtinMode = complexityMode(for: viewID) else { return }
        state.hiddenColumnIDs = Set(schema.businessColumns.map(\.id)).subtracting(builtinMode.visibleColumnIDs)
    }

    static func tableDirectoryURL(packageURL: URL, tableID: String, relativePath: String?) -> URL {
        if tableID == FocalMTableIdentifiers.primaryTableID { return packageURL }
        let rawRel = relativePath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidate = rawRel.isEmpty ? "tables/\(tableID)" : rawRel
        if let safe = try? PackagePathValidator.resolveSafeURL(relativePath: candidate, inside: packageURL) {
            return safe
        }
        return packageURL.appendingPathComponent("tables", isDirectory: true).appendingPathComponent(tableID, isDirectory: true)
    }

    static func defaultWorkbenchState() -> TableWorkbenchState {
        TableWorkbenchState(widthMode: .fitWindow)
    }

    func seedTasksDefaults(mode: FocalMacComplexityMode, schema: TableSchema) {
        let tid = FocalMTableIdentifiers.primaryTableID
        let builtins = Self.builtinTasksViewItems()
        viewSpaceItemsByTableID[tid] = builtins
        tableDatasetIDs[tid] = FocalMTableIdentifiers.tasksDatasetID
        viewStoresByTableID[tid] = ViewStore(views: builtins.map(\.config), activeViewID: mode.viewID)
        activeViewIDByTableID[tid] = mode.viewID
        var state = statesByTableID[tid] ?? Self.defaultWorkbenchState()
        if let item = builtins.first(where: { $0.id == mode.viewID }) {
            state.applyViewSpaceItem(item, schema: schema)
        }
        Self.syncBuiltinHiddenDefaults(state: &state, for: mode.viewID, schema: schema)
        statesByTableID[tid] = state
    }

    func attach(packageURL: URL?, initialTasksMode: FocalMacComplexityMode, tasksSchema: TableSchema) {
        activePackageURL = packageURL?.standardizedFileURL
        guard activePackageURL != nil else { reset(tasksMode: initialTasksMode, tasksSchema: tasksSchema); return }
        loadTable(tableID: FocalMTableIdentifiers.primaryTableID, datasetID: FocalMTableIdentifiers.tasksDatasetID, schema: tasksSchema, relativePath: nil, preferredActiveViewID: initialTasksMode.viewID)
    }

    func reset(tasksMode: FocalMacComplexityMode = .lightList, tasksSchema: TableSchema = FocalMTableSchemaBootstrap.tasksSchema) {
        activePackageURL = nil; tableRelativePaths.removeAll(); tableDatasetIDs.removeAll()
        statesByTableID.removeAll(); viewStoresByTableID.removeAll()
        viewSpaceItemsByTableID.removeAll(); activeViewIDByTableID.removeAll()
        errorMessage = nil
        seedTasksDefaults(mode: tasksMode, schema: tasksSchema)
        stateRevision &+= 1
    }

    func loadTable(tableID: String, datasetID: DatasetID, schema: TableSchema, relativePath: String? = nil, preferredActiveViewID: ViewID? = nil) {
        if let relativePath { tableRelativePaths[tableID] = relativePath }
        tableDatasetIDs[tableID] = datasetID
        let builtins = (tableID == FocalMTableIdentifiers.primaryTableID) ? Self.builtinTasksViewItems() : []
        var loadedCustom: [ViewSpaceItem] = []
        var diskActiveID: ViewID?
        if let pkgURL = activePackageURL {
            let tableDir = Self.tableDirectoryURL(packageURL: pkgURL, tableID: tableID, relativePath: tableRelativePaths[tableID])
            let loaded = readPersistedViews(at: tableDir, fallbackDatasetID: datasetID)
            let builtinIDs = Set(builtins.map(\.id))
            loadedCustom = loaded.items.filter { !builtinIDs.contains($0.id) && !$0.metadata.isBuiltin }
            diskActiveID = loaded.activeViewID
        }
        let merged = builtins + loadedCustom
        let resolvedActive = [diskActiveID, preferredActiveViewID, merged.first?.id]
            .compactMap { $0 }
            .first(where: { id in merged.contains(where: { $0.id == id }) })
        viewSpaceItemsByTableID[tableID] = merged
        viewStoresByTableID[tableID] = ViewStore(views: merged.map(\.config), activeViewID: resolvedActive)
        if let resolvedActive { activeViewIDByTableID[tableID] = resolvedActive } else { activeViewIDByTableID.removeValue(forKey: tableID) }
        var state = statesByTableID[tableID] ?? Self.defaultWorkbenchState()
        if let resolvedActive, let activeItem = merged.first(where: { $0.id == resolvedActive }) {
            state.applyViewSpaceItem(activeItem, schema: schema)
            if tableID == FocalMTableIdentifiers.primaryTableID { Self.syncBuiltinHiddenDefaults(state: &state, for: activeItem.id, schema: schema) }
        }
        statesByTableID[tableID] = state
        stateRevision &+= 1
    }

    func saveTable(tableID: String) throws {
        guard let pkgURL = activePackageURL else { return }
        let tableDir = Self.tableDirectoryURL(packageURL: pkgURL, tableID: tableID, relativePath: tableRelativePaths[tableID])
        let items = viewSpaceItemsByTableID[tableID] ?? []
        let customItems = items.filter { !$0.metadata.isBuiltin }
        let activeID = activeViewIDByTableID[tableID] ?? items.first?.id
        let doc = ViewSpaceSessionIsolation.sanitize(ViewSpaceCatalogDocument(activeViewID: activeID, customViews: customItems))
        let viewSpaceURL = try PackagePathValidator.resolveSafeURL(relativePath: Self.viewSpaceRelativePath, inside: tableDir)
        let viewsDir = viewSpaceURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: viewsDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(doc).write(to: viewSpaceURL, options: .atomic)
        let baseDoc = exportPackageViewDocument(for: tableID)
        let baseURL = try PackagePathValidator.resolveSafeURL(relativePath: Self.baseViewsRelativePath, inside: tableDir)
        try encoder.encode(baseDoc).write(to: baseURL, options: .atomic)
        stateRevision &+= 1
    }

    func exportPackageViewDocument(for tableID: String) -> PackageViewDocument {
        ViewStorePackageCodec.toPackageViewDocument(viewStore(for: tableID))
    }

    @discardableResult
    func selectView(tableID: String, viewID: ViewID, schema: TableSchema, persist: Bool = true) -> FocalMacComplexityMode? {
        guard let item = viewSpaceItems(for: tableID).first(where: { $0.id == viewID }) else { return nil }
        activeViewIDByTableID[tableID] = viewID
        var store = viewStore(for: tableID)
        store.setActiveView(id: viewID)
        viewStoresByTableID[tableID] = store
        var state = statesByTableID[tableID] ?? Self.defaultWorkbenchState()
        state.applyViewSpaceItem(item, schema: schema)
        if tableID == FocalMTableIdentifiers.primaryTableID { Self.syncBuiltinHiddenDefaults(state: &state, for: item.id, schema: schema) }
        statesByTableID[tableID] = state
        if persist { try? saveTable(tableID: tableID) }
        stateRevision &+= 1
        return tableID == FocalMTableIdentifiers.primaryTableID ? Self.complexityMode(for: viewID) : nil
    }

    func syncTasksMode(_ mode: FocalMacComplexityMode, schema: TableSchema) {
        let tid = FocalMTableIdentifiers.primaryTableID
        if viewSpaceItemsByTableID[tid]?.isEmpty ?? true {
            seedTasksDefaults(mode: mode, schema: schema)
            return
        }
        _ = selectView(tableID: tid, viewID: mode.viewID, schema: schema, persist: true)
    }

    @discardableResult
    func saveCustomView(tableID: String, name: String, datasetID: DatasetID, schema: TableSchema, businessType: String? = nil, makeActive: Bool = true) throws -> ViewSpaceItem {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ViewSpaceMutationError.emptyName }
        let state = workbenchState(for: tableID)
        let newID = ViewID("view_\(UUID().uuidString.prefix(8).lowercased())")
        let item = state.toViewSpaceItem(id: newID, datasetID: datasetID, schema: schema, name: trimmed, businessType: businessType)
        var items = viewSpaceItems(for: tableID)
        items.append(item)
        viewSpaceItemsByTableID[tableID] = items
        var store = viewStore(for: tableID)
        store.addView(item.config, makeActive: makeActive)
        viewStoresByTableID[tableID] = store
        if makeActive { activeViewIDByTableID[tableID] = item.id }
        try saveTable(tableID: tableID)
        return item
    }

    func deleteCustomView(tableID: String, viewID: ViewID) throws {
        var items = viewSpaceItems(for: tableID)
        guard let idx = items.firstIndex(where: { $0.id == viewID }) else { throw ViewSpaceMutationError.notFound(viewID) }
        guard !items[idx].metadata.isBuiltin else { throw ViewSpaceMutationError.builtinReadOnly(viewID) }
        items.remove(at: idx)
        viewSpaceItemsByTableID[tableID] = items
        var store = viewStore(for: tableID)
        store.removeView(id: viewID)
        viewStoresByTableID[tableID] = store
        if activeViewIDByTableID[tableID] == viewID {
            activeViewIDByTableID[tableID] = store.activeViewID ?? items.first?.id
        }
        try saveTable(tableID: tableID)
    }

    func workbenchState(for tableID: String) -> TableWorkbenchState { statesByTableID[tableID] ?? Self.defaultWorkbenchState() }
    func viewStore(for tableID: String) -> ViewStore { viewStoresByTableID[tableID] ?? ViewStore() }
    func viewSpaceItems(for tableID: String) -> [ViewSpaceItem] { viewSpaceItemsByTableID[tableID] ?? [] }
    func activeViewID(for tableID: String) -> ViewID? { activeViewIDByTableID[tableID] }
    func activeViewItem(for tableID: String) -> ViewSpaceItem? {
        guard let id = activeViewIDByTableID[tableID] else { return nil }
        return viewSpaceItems(for: tableID).first(where: { $0.id == id })
    }

    func activeVisibleColumnIDs(for tableID: String, schema: TableSchema) -> [ColumnID]? {
        guard let item = activeViewItem(for: tableID) else { return nil }
        let ordered = item.config.orderedVisibleColumnIDs(in: schema)
        return ordered.isEmpty ? nil : ordered
    }

    func replaceViewSpaceItem(_ updated: ViewSpaceItem, for tableID: String) {
        guard var items = viewSpaceItemsByTableID[tableID], let idx = items.firstIndex(where: { $0.id == updated.id }) else { return }
        items[idx] = updated
        viewSpaceItemsByTableID[tableID] = items
        var store = viewStore(for: tableID)
        store.updateView(updated.config)
        viewStoresByTableID[tableID] = store
    }

    func updateWorkbenchState(for tableID: String, _ mutate: (inout TableWorkbenchState) -> Void) {
        var next = statesByTableID[tableID] ?? Self.defaultWorkbenchState()
        mutate(&next)
        statesByTableID[tableID] = next
        stateRevision &+= 1
    }

    func setSearchQuery(_ query: String, for tableID: String) { updateWorkbenchState(for: tableID) { $0.searchQuery = query; $0.currentPage = 0 } }
    func setFilterRules(_ rules: [TableFilterRule], for tableID: String) { updateWorkbenchState(for: tableID) { $0.filterRules = rules; $0.currentPage = 0 } }
    func toggleHeaderSort(columnID: ColumnID, append: Bool, for tableID: String) { updateWorkbenchState(for: tableID) { $0.toggleHeaderSort(columnID: columnID, append: append) } }
    func setGroupBy(columnID: ColumnID?, for tableID: String) { updateWorkbenchState(for: tableID) { $0.groupByColumnID = columnID; $0.collapsedGroupKeys.removeAll(); $0.currentPage = 0 } }
    func toggleCollapsedGroup(key: String, for tableID: String) {
        updateWorkbenchState(for: tableID) {
            if $0.collapsedGroupKeys.contains(key) { $0.collapsedGroupKeys.remove(key) } else { $0.collapsedGroupKeys.insert(key) }
        }
    }
    func clearQueryState(for tableID: String) {
        updateWorkbenchState(for: tableID) { $0.resetFilters(); $0.multiSorts.removeAll(); $0.sortColumnID = nil; $0.groupByColumnID = nil; $0.collapsedGroupKeys.removeAll(); $0.currentPage = 0 }
    }

    private func readPersistedViews(at tableDir: URL, fallbackDatasetID: DatasetID) -> (items: [ViewSpaceItem], activeViewID: ViewID?) {
        let fm = FileManager.default
        if let vsURL = try? PackagePathValidator.resolveSafeURL(relativePath: Self.viewSpaceRelativePath, inside: tableDir),
           fm.fileExists(atPath: vsURL.path),
           let data = try? Data(contentsOf: vsURL),
           let doc = try? JSONDecoder().decode(ViewSpaceCatalogDocument.self, from: data) {
            let clean = ViewSpaceSessionIsolation.sanitize(doc)
            return (clean.customViews, clean.activeViewID)
        }
        if let baseURL = try? PackagePathValidator.resolveSafeURL(relativePath: Self.baseViewsRelativePath, inside: tableDir),
           fm.fileExists(atPath: baseURL.path),
           let data = try? Data(contentsOf: baseURL),
           let doc = try? JSONDecoder().decode(PackageViewDocument.self, from: data) {
            let store = ViewStorePackageCodec.fromPackageViewDocument(doc)
            let items = store.views.map { ViewSpaceItem(config: $0, metadata: ViewSpaceMetadata(revision: 1)) }
            return (items, store.activeViewID)
        }
        _ = fallbackDatasetID
        return ([], nil)
    }
}
#endif
