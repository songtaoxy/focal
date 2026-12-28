#if os(macOS)
import Combine
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench

/// Main-actor session controller bridging `FocalMTableSchemaBootstrap`, `VaultSyncCoordinator`,
/// dual-mode `ViewID` switching, `parent_id` folding, and weighted progress rollup.
@MainActor
final class FocalMacMTableSessionController: ObservableObject {
    private static let modeDefaultsKey = "focal.mac.mtable.complexityMode"
    private static let isoFormatter: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt
    }()

    @Published private(set) var mode: FocalMacComplexityMode
    @Published var activeTableID: String = FocalMTableIdentifiers.primaryTableID
    @Published var activeTab: FocalMacSheetTab = .tasks
    @Published var sheetCatalog: PackageMultiTableCatalog?
    @Published var sheets: [FocalSheetDescriptor] = []
    @Published var sheetStates: [String: FocalSheetState] = [:]
    @Published private(set) var renderedSnapshot: DatasetSnapshot
    @Published private(set) var contactsSnapshot: DatasetSnapshot
    @Published private(set) var hierarchyContext: HierarchyTreeRenderContext
    @Published private(set) var summary: FocalWeightedProgressSummary = .init()
    @Published private(set) var collapsedRowIDs: Set<RowID> = []
    @Published var selectedRowID: RowID?
    @Published var selectedRowIDs: Set<RowID> = []
    @Published var selectionAnchorRowID: RowID?
    @Published var selectedColumnID: ColumnID?
    @Published var contactsSelectedRowID: RowID?
    @Published var contactsSelectedColumnID: ColumnID?
    @Published var returnStack: [FocalSheetReturnTarget] = []
    @Published var isDeleteConfirmPresented: Bool = false
    @Published var deleteImpactPreview: FocalBatchDeleteImpact?
    @Published var pendingRevealTarget: FocalPendingRevealTarget?
    @Published var pendingSheetRevealTarget: FocalSheetRevealTarget?
    private var nextRevealToken: UInt64 = 0
    /// Decoupled right inspector visibility; selecting or double-clicking a grid cell never flips this on.
    @Published var isInspectorPresented: Bool = false
    @Published var isSyncing: Bool = false
    @Published var lastSyncNote: String?
    @Published var errorMessage: String?
    @Published private(set) var renderRevision: UInt64 = 0
    @Published private(set) var contactsRenderRevision: UInt64 = 0
    @Published var sheetRenderRevision: UInt64 = 0
    @Published private(set) var rowCount: Int = 0
    @Published var activeVaultRootURL: URL?

    var syncCoordinator: VaultSyncCoordinator?
    let graphIndexService = FocalMacGraphIndexService()
    let workbenchController = FocalMacWorkbenchStateController()
    @Published var sidebarFilterContext = FocalSidebarFilterContext()
    @Published var groupHeadersByRowIndex: [Int: GridGroupHeaderInfo] = [:]
    @Published var groupCounts: [(label: String, count: Int)] = []
    @Published var activeSortSummary: String = "未排序"
    var tableStores: [String: PackageStore] = [:]
    var baseRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
    var contactsBaseRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
    var sourceRevision: UInt64 = 0
    var contactsSourceRevision: UInt64 = 0
    private var childIDsByParent: [RowID: [RowID]] = [:]

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.modeDefaultsKey)
        let initialMode = saved.flatMap(FocalMacComplexityMode.init(rawValue:)) ?? .lightList
        self.mode = initialMode
        let schema = TableSchema(columns: initialMode.visibleColumns)
        let base = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.tasksDatasetID, generation: 0, schema: schema, rows: [])
        self.renderedSnapshot = DatasetSnapshot(base: base, schema: schema)
        let contactsSchema = FocalMTableSchemaBootstrap.contactsSchema
        let contactsBase = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.contactsDatasetID, generation: 0, schema: contactsSchema, rows: [])
        self.contactsSnapshot = DatasetSnapshot(base: contactsBase, schema: contactsSchema)
        self.hierarchyContext = HierarchyTreeRenderContext(isTreeMode: true, treeColumnIndex: 1, rowsByIndex: [:], collapsedRowIDs: [])
        self.workbenchController.seedTasksDefaults(mode: initialMode, schema: FocalMTableSchemaBootstrap.tasksSchema)
    }

    var activeTasksViewID: ViewID {
        workbenchController.activeViewID(for: FocalMTableIdentifiers.primaryTableID) ?? mode.viewID
    }

    func selectTasksView(_ viewID: ViewID) {
        if let mapped = workbenchController.selectView(
            tableID: FocalMTableIdentifiers.primaryTableID,
            viewID: viewID,
            schema: FocalMTableSchemaBootstrap.tasksSchema
        ) {
            mode = mapped
            UserDefaults.standard.set(mapped.rawValue, forKey: Self.modeDefaultsKey)
        }
        rebuildProjection()
    }

    func switchMode(_ next: FocalMacComplexityMode) {
        guard mode != next || activeTasksViewID != next.viewID else { return }
        mode = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.modeDefaultsKey)
        workbenchController.syncTasksMode(next, schema: FocalMTableSchemaBootstrap.tasksSchema)
        rebuildProjection()
    }

    func toggleCollapse(rowID: RowID) {
        guard !(childIDsByParent[rowID] ?? []).isEmpty else { return }
        if collapsedRowIDs.contains(rowID) {
            collapsedRowIDs.remove(rowID)
        } else {
            collapsedRowIDs.insert(rowID)
        }
        rebuildProjection()
    }

    func hasChildren(_ rowID: RowID) -> Bool {
        !(childIDsByParent[rowID] ?? []).isEmpty
    }

    /// Toggles the right record inspector independently from grid row selection.
    /// When opening with no valid row selected, focuses the first available row automatically.
    func toggleInspector() {
        if isInspectorPresented {
            isInspectorPresented = false
            return
        }
        let hasValidSelection = selectedRowID.map { id in
            baseRows.contains(where: { $0.id == id })
        } ?? false
        if !hasValidSelection {
            selectedRowID = visibleRowIDsInOrder().first ?? baseRows.first?.id
        }
        if selectedRowID != nil {
            isInspectorPresented = true
        }
    }

    func rawValue(rowID: RowID, columnID: ColumnID) -> String {
        (baseRows.first(where: { $0.id == rowID })?.rawCells[columnID] ?? nil) ?? ""
    }

    func toggleRowDone(rowID: RowID) async {
        let current = rawValue(rowID: rowID, columnID: FocalMTableColumns.status).lowercased()
        let next = (current == "done") ? "todo" : "done"
        await setStatus(rowID: rowID, to: next)
    }

    func setStatus(rowID: RowID, to status: String) async {
        var updates: [ColumnID: String?] = [FocalMTableColumns.status: status]
        if status == "done" {
            updates[FocalMTableColumns.progress] = "100"
            updates[FocalMTableColumns.doneAt] = Self.isoFormatter.string(from: Date())
        } else {
            let prevProgress = rawValue(rowID: rowID, columnID: FocalMTableColumns.progress)
            if prevProgress == "100" { updates[FocalMTableColumns.progress] = "0" }
            updates[FocalMTableColumns.doneAt] = nil
        }
        await applyUpdates(rowID: rowID, updates: updates)
    }

    func setCellValue(rowID: RowID, columnID: ColumnID, value: String?) async {
        if columnID == FocalMTableColumns.status, let status = value?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
            await setStatus(rowID: rowID, to: status.lowercased())
            return
        }
        var updates: [ColumnID: String?] = [columnID: value]
        if columnID == FocalMTableColumns.progress, let raw = value, let num = Double(raw), num >= 100 {
            updates[FocalMTableColumns.progress] = "100"
            updates[FocalMTableColumns.status] = "done"
            if rawValue(rowID: rowID, columnID: FocalMTableColumns.doneAt).isEmpty {
                updates[FocalMTableColumns.doneAt] = Self.isoFormatter.string(from: Date())
            }
        }
        await applyUpdates(rowID: rowID, updates: updates)
    }

    func insertQuickTodo(title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let coord = syncCoordinator else { return }
        do {
            let rowID = try await coord.insertLightweightTodo(title: trimmed)
            await reloadFromStore(coord)
            selectedRowID = rowID
            lastSyncNote = "已新增轻量待办（0 .md）"
        } catch {
            errorMessage = "新增待办失败：\(FocalMacGroupRowSupport.formatError(error))"
        }
    }

    func dismissError() { errorMessage = nil }

    func applyContactsSnapshot(
        _ snapshot: DatasetSnapshot,
        rows: [(id: RowID, rawCells: [ColumnID: String?])],
        sourceRevision: UInt64
    ) {
        contactsBaseRows = rows
        contactsSourceRevision = sourceRevision
        contactsSnapshot = snapshot
        contactsRenderRevision &+= 1
    }

    func clearContactsMirror() {
        let contactsSchema = FocalMTableSchemaBootstrap.contactsSchema
        let contactsBase = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.contactsDatasetID, generation: 0, schema: contactsSchema, rows: [])
        contactsBaseRows = []
        contactsSourceRevision = 0
        contactsSnapshot = DatasetSnapshot(base: contactsBase, schema: contactsSchema)
        contactsSelectedRowID = nil
        contactsSelectedColumnID = nil
        contactsRenderRevision &+= 1
    }

    func resetContactsState() {
        tableStores.removeValue(forKey: FocalMTableIdentifiers.contactsTableID)
        sheetStates.removeValue(forKey: FocalMTableIdentifiers.contactsTableID)
        clearContactsMirror()
        returnStack = []
        activeTab = .tasks
        activeTableID = FocalMTableIdentifiers.primaryTableID
    }

    func bumpTaskRenderRevision() {
        renderRevision &+= 1
    }

    var contactPickerItems: [FocalContactPickerItem] {
        FocalContactPickerItem.fromRows(contactsBaseRows)
    }

    func requestReveal(tableID: String, rowID: RowID, columnID: ColumnID? = nil) {
        nextRevealToken &+= 1
        pendingSheetRevealTarget = FocalSheetRevealTarget(tableID: tableID, rowID: rowID, columnID: columnID, token: nextRevealToken)
        if let tab = FocalSheetKind.legacyTab(for: tableID) {
            pendingRevealTarget = FocalPendingRevealTarget(tab: tab, rowID: rowID, columnID: columnID, token: nextRevealToken)
        }
    }

    func requestReveal(tab: FocalMacSheetTab, rowID: RowID, columnID: ColumnID? = nil) {
        let targetTableID = (tab == .contacts) ? FocalMTableIdentifiers.contactsTableID : FocalMTableIdentifiers.primaryTableID
        requestReveal(tableID: targetTableID, rowID: rowID, columnID: columnID)
    }

    func clearPendingRevealTarget(token: UInt64) {
        if pendingRevealTarget?.token == token { pendingRevealTarget = nil }
        if pendingSheetRevealTarget?.token == token { pendingSheetRevealTarget = nil }
    }

    func createContactPickerItem(name: String) async -> FocalContactPickerItem? {
        guard let rowID = await insertContact(name: name),
              let row = contactsBaseRows.first(where: { $0.id == rowID }) else { return nil }
        return FocalContactPickerItem.from(row: row)
    }

    func rebuildProjection() {
        let tid = FocalMTableIdentifiers.primaryTableID
        let projection = FocalMacMTableProjectionBuilder.build(
            rows: baseRows,
            mode: mode,
            collapsedRowIDs: collapsedRowIDs,
            revision: sourceRevision &+ renderRevision &+ 1,
            workbenchState: workbenchController.workbenchState(for: tid),
            visibleColumnIDsOverride: workbenchController.activeVisibleColumnIDs(for: tid, schema: FocalMTableSchemaBootstrap.tasksSchema),
            sidebarContext: sidebarFilterContext
        )
        childIDsByParent = projection.childIDsByParent
        renderedSnapshot = projection.snapshot
        hierarchyContext = projection.hierarchyContext
        summary = projection.summary
        groupHeadersByRowIndex = projection.groupHeadersByRowIndex
        groupCounts = projection.groupCounts
        activeSortSummary = projection.sortSummary
        rowCount = baseRows.count
        renderRevision &+= 1
    }
}
#endif
