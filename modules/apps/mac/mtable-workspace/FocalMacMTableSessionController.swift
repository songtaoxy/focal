#if os(macOS)
import Combine
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableSurface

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
    @Published private(set) var renderedSnapshot: DatasetSnapshot
    @Published private(set) var hierarchyContext: HierarchyTreeRenderContext
    @Published private(set) var summary: FocalWeightedProgressSummary = .init()
    @Published private(set) var collapsedRowIDs: Set<RowID> = []
    @Published var selectedRowID: RowID?
    @Published var selectedColumnID: ColumnID?
    /// Decoupled right inspector visibility; selecting or double-clicking a grid cell never flips this on.
    @Published var isInspectorPresented: Bool = false
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncNote: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var renderRevision: UInt64 = 0
    @Published private(set) var rowCount: Int = 0
    @Published private(set) var activeVaultRootURL: URL?

    private var syncCoordinator: VaultSyncCoordinator?
    private var baseRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
    private var sourceRevision: UInt64 = 0
    private var childIDsByParent: [RowID: [RowID]] = [:]

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.modeDefaultsKey)
        let initialMode = saved.flatMap(FocalMacComplexityMode.init(rawValue:)) ?? .lightList
        self.mode = initialMode
        let schema = TableSchema(columns: initialMode.visibleColumns)
        let base = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.tasksDatasetID, generation: 0, schema: schema, rows: [])
        self.renderedSnapshot = DatasetSnapshot(base: base, schema: schema)
        self.hierarchyContext = HierarchyTreeRenderContext(isTreeMode: true, treeColumnIndex: 1, rowsByIndex: [:], collapsedRowIDs: [])
    }

    func attach(vaultRootPath: String?) async {
        guard let rawPath = vaultRootPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPath.isEmpty else {
            FocalMacVaultCaptureBridge.shared.unbind(controller: self)
            syncCoordinator = nil
            activeVaultRootURL = nil
            baseRows = []
            rebuildProjection()
            return
        }
        let nextURL = URL(fileURLWithPath: rawPath, isDirectory: true).standardizedFileURL
        if activeVaultRootURL == nextURL, syncCoordinator != nil { return }
        activeVaultRootURL = nextURL
        isSyncing = true
        errorMessage = nil
        do {
            let coord = try await FocalMacVaultCaptureBridge.shared.coordinator(for: nextURL)
            syncCoordinator = coord
            FocalMacVaultCaptureBridge.shared.bind(controller: self)
            let report = try await coord.ingestMarkdownChanges()
            let snap = await coord.store.snapshot
            baseRows = LegacyPackageReader.snapshotRows(snap)
            sourceRevision = snap.token.revision
            lastSyncNote = "已同步 \(baseRows.count) 条（新增 \(report.insertedCount) / 更新 \(report.updatedCount)）"
            rebuildProjection()
        } catch {
            errorMessage = "打开 focal.mtable 失败：\(error.localizedDescription)"
        }
        isSyncing = false
    }

    func resyncMarkdown() async {
        guard let coord = syncCoordinator else { return }
        isSyncing = true
        errorMessage = nil
        do {
            let report = try await coord.ingestMarkdownChanges()
            await reloadFromStore(coord)
            lastSyncNote = "同步完成：新增 \(report.insertedCount) · 更新 \(report.updatedCount) · 移动 \(report.movedCount)"
        } catch {
            errorMessage = "同步 .md 失败：\(error.localizedDescription)"
        }
        isSyncing = false
    }

    func switchMode(_ next: FocalMacComplexityMode) {
        guard mode != next else { return }
        mode = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.modeDefaultsKey)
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
            selectedRowID = renderedSnapshot.rowID(at: 0) ?? baseRows.first?.id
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
            errorMessage = "新增待办失败：\(error.localizedDescription)"
        }
    }

    func handleFileURLDrop(urls: [URL], targetRowID: RowID?) async {
        guard !urls.isEmpty, let coord = syncCoordinator, let vaultURL = activeVaultRootURL else { return }
        if let targetRowID, let first = urls.first {
            let normalized = relativeOrNormalizedPath(for: first, vaultRoot: vaultURL)
            let targetColumn = first.pathExtension.lowercased() == "md" ? FocalMTableColumns.sourceMD : FocalMTableColumns.artifactPath
            await applyUpdates(rowID: targetRowID, updates: [targetColumn: normalized])
            lastSyncNote = "已关联：\(first.lastPathComponent)"
            return
        }
        let mdURLs = urls.filter { $0.pathExtension.lowercased() == "md" }
        guard !mdURLs.isEmpty else { return }
        isSyncing = true
        do {
            let report = try await coord.ingestMarkdownChanges(at: mdURLs)
            await reloadFromStore(coord)
            lastSyncNote = "拖入同步：新增 \(report.insertedCount) · 更新 \(report.updatedCount)"
        } catch {
            errorMessage = "拖入同步失败：\(error.localizedDescription)"
        }
        isSyncing = false
    }

    func dismissError() { errorMessage = nil }

    private func applyUpdates(rowID: RowID, updates: [ColumnID: String?]) async {
        guard let coord = syncCoordinator else { return }
        do {
            _ = try await coord.applyMTableEdit(rowID: rowID, updates: updates, writeBackImmediately: true)
            await reloadFromStore(coord)
        } catch {
            errorMessage = "写回失败：\(error.localizedDescription)"
        }
    }

    func refreshFromBridge(rowID: RowID?, note: String) async {
        guard let coord = syncCoordinator else { return }
        await reloadFromStore(coord)
        if let rowID { selectedRowID = rowID }
        lastSyncNote = note
    }

    /// Reopens `VaultSyncCoordinator` after baseline compact/restore advances disk generation.
    func reopenAfterBaselineMutation(note: String) async {
        guard let vaultURL = activeVaultRootURL else { return }
        do {
            let coord = try await FocalMacVaultCaptureBridge.shared.reopenCoordinator(for: vaultURL)
            syncCoordinator = coord
            await reloadFromStore(coord)
            lastSyncNote = note
        } catch {
            errorMessage = "重开 focal.mtable 失败：\(error.localizedDescription)"
        }
    }

    var activeSyncCoordinator: VaultSyncCoordinator? { syncCoordinator }

    func handleRecordFormSynced(rowID: RowID, writeResult: MTableToMDWriteResult?) async {
        let note: String
        switch writeResult {
        case .written(_, let rel, _): note = "已写回：\(rel)"
        case .deferredICloudPlaceholder: note = "已保存（原文云端同步中）"
        case .deferredMissingFile: note = "已保存（原文待就绪）"
        case .unchanged, .skippedNoSourceFile, nil: note = "表单已更新并刷新网格"
        }
        await refreshFromBridge(rowID: rowID, note: note)
    }

    private func reloadFromStore(_ coord: VaultSyncCoordinator) async {
        let snap = await coord.store.snapshot
        baseRows = LegacyPackageReader.snapshotRows(snap)
        sourceRevision = snap.token.revision
        rebuildProjection()
    }

    private func rebuildProjection() {
        let projection = FocalMacMTableProjectionBuilder.build(
            rows: baseRows,
            mode: mode,
            collapsedRowIDs: collapsedRowIDs,
            revision: sourceRevision &+ renderRevision &+ 1
        )
        childIDsByParent = projection.childIDsByParent
        renderedSnapshot = projection.snapshot
        hierarchyContext = projection.hierarchyContext
        summary = projection.summary
        rowCount = baseRows.count
        renderRevision &+= 1
    }

    private func relativeOrNormalizedPath(for url: URL, vaultRoot: URL) -> String {
        let stdPath = url.standardizedFileURL.path
        let rootPrefix = vaultRoot.standardizedFileURL.path.hasSuffix("/")
            ? vaultRoot.standardizedFileURL.path
            : vaultRoot.standardizedFileURL.path + "/"
        if stdPath.hasPrefix(rootPrefix) {
            return String(stdPath.dropFirst(rootPrefix.count))
        }
        return EntityAndPathFieldCodec.normalizePath(stdPath)
    }
}
#endif
