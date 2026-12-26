#if os(macOS)
import AppKit
import Combine
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableSurface
import MTableWorkbench

/// Main-actor controller owning `BaselineWorkbenchState` for desktop `projectEng` mode.
/// Drives `BaselineComparisonBarState`, `BaselineOverlayContext`, changed-only filtering,
/// ghost rows, and non-destructive baseline create / rollback flows.
@MainActor
final class FocalMacBaselineController: ObservableObject {
    @Published private(set) var workbenchState = BaselineWorkbenchState()
    @Published private(set) var barState = BaselineComparisonBarState()
    @Published private(set) var overlayContext: BaselineOverlayContext?
    @Published private(set) var overlayRevision: UInt64 = 0
    @Published var isCreateSheetPresented = false
    @Published var restoreTarget: BaselineRecord?
    @Published private(set) var lastRestoreResult: FocalBaselineRestoreResult?
    @Published private(set) var lastGitTagSuggestion: FocalBaselineGitTagSuggestion?
    @Published private(set) var statusNote: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isBusy = false

    private var coordinator: FocalBaselineCoordinator?
    private var activeVaultURL: URL?
    private var packageURL: URL?
    private var mountedExternalSnapshot: BaselineLoadedSnapshot?

    func attach(vaultRootURL: URL?) {
        let next = vaultRootURL?.standardizedFileURL
        guard activeVaultURL != next || (next != nil && coordinator == nil) else { return }
        activeVaultURL = next
        mountedExternalSnapshot = nil
        lastRestoreResult = nil
        lastGitTagSuggestion = nil
        statusNote = nil
        errorMessage = nil
        workbenchState = BaselineWorkbenchState()
        overlayContext = nil
        guard let next else {
            coordinator = nil; packageURL = nil; rebuildDerivedState(); return
        }
        coordinator = FocalBaselineCoordinator(vaultRootURL: next)
        packageURL = next.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
        refreshBaselines()
    }

    func refreshBaselines() {
        guard let coord = coordinator else { workbenchState.availableBaselines = []; rebuildDerivedState(); return }
        do {
            let records = try coord.listBaselines()
            workbenchState.availableBaselines = records
            if let activeID = workbenchState.activeBaselineID, mountedExternalSnapshot == nil, !records.contains(where: { $0.id == activeID }) {
                clearComparisonState()
            } else if let active = records.first(where: { $0.id == workbenchState.activeBaselineID }) {
                lastGitTagSuggestion = coord.recommendedGitTag(for: active)
            }
            rebuildDerivedState()
        } catch {
            errorMessage = "读取基线列表失败：\(error.localizedDescription)"
        }
    }

    func presentCreateSheet() { errorMessage = nil; isCreateSheetPresented = true }
    func dismissCreateSheet() { isCreateSheetPresented = false }
    func dismissRestoreSheet() { restoreTarget = nil }
    func dismissStatus() { statusNote = nil }
    func dismissError() { errorMessage = nil }
    func handleRenameUnsupported() { statusNote = "当前存储不支持直接重命名，可新建并锁定新基线" }

    func requestRestoreActiveOrLatest() {
        restoreTarget = workbenchState.activeBaselineID.flatMap { id in workbenchState.availableBaselines.first { $0.id == id } }
            ?? workbenchState.availableBaselines.first
    }

    func requestRestore(id: String) {
        restoreTarget = workbenchState.availableBaselines.first { $0.id == id }
    }

    func createBaseline(title: String, slug: String? = nil, note: String? = nil, isPinned: Bool = false, onPostCompact: (@MainActor () async -> Void)? = nil) async -> BaselineRecord? {
        guard let coord = coordinator else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "请输入里程碑基线名称"; return nil }
        isBusy = true; errorMessage = nil; defer { isBusy = false }
        do {
            let cleanSlug = slug?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let record = try await coord.createBaseline(title: trimmed, slug: cleanSlug?.isEmpty == false ? cleanSlug : nil, note: cleanNote?.isEmpty == false ? cleanNote : nil, isPinned: isPinned)
            lastGitTagSuggestion = coord.recommendedGitTag(for: record)
            await onPostCompact?(); refreshBaselines(); isCreateSheetPresented = false
            statusNote = "已创建基线「\(record.title)」"; return record
        } catch {
            errorMessage = "创建基线失败：\(error.localizedDescription)"; return nil
        }
    }

    func selectBaseline(id: String) async {
        guard let coord = coordinator else { return }
        isBusy = true; errorMessage = nil; mountedExternalSnapshot = nil; workbenchState.externalMountPath = nil
        defer { isBusy = false }
        do {
            let loaded = try coord.loadBaselineSnapshot(id: id)
            let diffResult = try coord.diffAgainstBaseline(id: id)
            applyLoadedComparison(loaded: loaded, diff: diffResult.primaryTableDiff, externalPath: nil)
            if let rec = workbenchState.availableBaselines.first(where: { $0.id == id }) {
                lastGitTagSuggestion = coord.recommendedGitTag(for: rec)
            }
            statusNote = "已切换基线对比：\(loaded.title)"
        } catch {
            errorMessage = "加载基线对比失败：\(error.localizedDescription)"
        }
    }

    func refreshActiveDiffIfComparing() {
        guard workbenchState.isComparing, let activeID = workbenchState.activeBaselineID else { return }
        do {
            if let external = mountedExternalSnapshot, let pkgURL = packageURL {
                workbenchState.currentDiff = try diffExternal(external, against: pkgURL)
            } else if let coord = coordinator {
                workbenchState.currentDiff = try coord.diffAgainstBaseline(id: activeID).primaryTableDiff
            }
            rebuildDerivedState()
        } catch {
            errorMessage = "刷新基线差异失败：\(error.localizedDescription)"
        }
    }

    func exitComparison() { clearComparisonState(); statusNote = "已退出基线对比"; rebuildDerivedState() }
    func toggleFilterChangedRowsOnly() { workbenchState.filterChangedRowsOnly.toggle(); rebuildDerivedState() }
    func toggleGhostRows() { workbenchState.showRemovedGhostRows.toggle(); rebuildDerivedState() }

    func togglePin(id: String) {
        guard let pkgURL = packageURL, let rec = workbenchState.availableBaselines.first(where: { $0.id == id }) else { return }
        do {
            _ = try PackageBaselineStore.setPinned(!rec.isPinned, baselineID: id, at: pkgURL)
            refreshBaselines()
            statusNote = rec.isPinned ? "已取消锁定「\(rec.title)」" : "已锁定基线「\(rec.title)」"
        } catch {
            errorMessage = "更新锁定状态失败：\(error.localizedDescription)"
        }
    }

    func deleteBaseline(id: String) {
        guard let pkgURL = packageURL else { return }
        do {
            _ = try PackageBaselineStore.deleteBaseline(id: id, at: pkgURL)
            if workbenchState.activeBaselineID == id { clearComparisonState() }
            refreshBaselines()
            statusNote = "已删除基线"
        } catch {
            errorMessage = "删除基线失败：\(error.localizedDescription)"
        }
    }

    func mountExternalPackageInteractive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.title = "选择历史 .mtable 包进行基线对比"; panel.prompt = "挂载对比"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        mountExternalPackage(url: url)
    }

    func mountExternalPackage(url: URL) {
        guard let pkgURL = packageURL else { return }
        do {
            let loaded = try PackageBaselineStore.mountExternalBaseline(at: url)
            let diff = try diffExternal(loaded, against: pkgURL)
            mountedExternalSnapshot = loaded
            applyLoadedComparison(loaded: loaded, diff: diff, externalPath: url.lastPathComponent)
            statusNote = "已挂载外部基线：\(url.lastPathComponent)"
        } catch {
            errorMessage = "挂载外部基线失败：\(error.localizedDescription)"
        }
    }

    func confirmRestore(id: String, syncCoordinator: VaultSyncCoordinator?, alignMarkdownYAML: Bool = true, onPostCompact: (@MainActor () async -> Void)? = nil) async -> FocalBaselineRestoreResult? {
        guard let coord = coordinator else { return nil }
        isBusy = true; errorMessage = nil; defer { isBusy = false }
        do {
            let result = try await coord.restoreBaseline(id: id, syncCoordinator: syncCoordinator, alignMarkdownYAML: alignMarkdownYAML)
            lastRestoreResult = result
            if let tag = result.recommendedGitTag { lastGitTagSuggestion = tag }
            await onPostCompact?()
            refreshBaselines()
            if workbenchState.activeBaselineID == id { refreshActiveDiffIfComparing() }
            let preserved = result.preservedUnlinkedMarkdownPaths.count
            statusNote = preserved > 0
                ? "已安全回滚（自动备份已创建，保留 \(preserved) 个未关联 .md）"
                : "已安全回滚（自动备份已创建，影响 \(result.affectedRowCount) 行）"
            return result
        } catch {
            errorMessage = "安全回滚失败：\(error.localizedDescription)"; return nil
        }
    }

    func copyGitTagCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        statusNote = "已复制推荐 Git Tag 命令"
    }

    func buildFilteredProjection(snapshot: DatasetSnapshot, hierarchyContext: HierarchyTreeRenderContext) -> (snapshot: DatasetSnapshot, hierarchyContext: HierarchyTreeRenderContext) {
        guard workbenchState.filterChangedRowsOnly, workbenchState.currentDiff != nil else { return (snapshot, hierarchyContext) }
        let rows = LegacyPackageReader.snapshotRows(snapshot)
        let allowed = Set(workbenchState.filteredRowIDs(from: rows.map(\.id)))
        var keptRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
        var remapped: [Int: HierarchyRowVisualInfo] = [:]
        for (oldIdx, row) in rows.enumerated() where allowed.contains(row.id) {
            if let info = hierarchyContext.rowsByIndex[oldIdx] { remapped[keptRows.count] = info }
            keptRows.append(row)
        }
        let base = BaseArenaSnapshot(datasetID: snapshot.token.datasetID, generation: snapshot.token.baseGeneration, schema: snapshot.schema, rows: keptRows)
        let filteredSnap = DatasetSnapshot(base: base, schema: snapshot.schema, token: snapshot.token)
        let filteredCtx = HierarchyTreeRenderContext(isTreeMode: hierarchyContext.isTreeMode, treeColumnIndex: hierarchyContext.treeColumnIndex, rowsByIndex: remapped, collapsedRowIDs: hierarchyContext.collapsedRowIDs, hiddenColumnIDs: hierarchyContext.hiddenColumnIDs, rolledUpRowIDsByColumn: hierarchyContext.rolledUpRowIDsByColumn, rollupCycleColumnIDs: hierarchyContext.rollupCycleColumnIDs)
        return (filteredSnap, filteredCtx)
    }

    private func diffExternal(_ loaded: BaselineLoadedSnapshot, against pkgURL: URL) throws -> TableBaselineDiff? {
        let catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
        let targets = try Dictionary(uniqueKeysWithValues: catalog.tables.map {
            ($0.id, try PackageMultiTableStore.loadTable(entry: $0, in: pkgURL).snapshot)
        })
        return BaselineDiffEngine.diffPackage(baseline: loaded, targetTables: targets).tableDiff(for: FocalMTableIdentifiers.primaryTableID)
    }

    private func applyLoadedComparison(loaded: BaselineLoadedSnapshot, diff: TableBaselineDiff?, externalPath: String?) {
        let primary = loaded.table(id: FocalMTableIdentifiers.primaryTableID) ?? loaded.tables.first
        workbenchState.activeBaselineID = loaded.sourceID
        workbenchState.activeBaselineTitle = loaded.title
        workbenchState.activeBaselineSnapshot = primary?.snapshot
        workbenchState.activeBaselineRawRowsByID = Dictionary(uniqueKeysWithValues: (primary?.rows ?? []).map { ($0.id, $0.rawCells) })
        workbenchState.activeBaselineHierarchy = primary?.hierarchy
        workbenchState.currentDiff = diff
        workbenchState.externalMountPath = externalPath
        rebuildDerivedState()
    }

    private func clearComparisonState() {
        mountedExternalSnapshot = nil
        workbenchState.activeBaselineID = nil; workbenchState.activeBaselineTitle = nil
        workbenchState.activeBaselineSnapshot = nil; workbenchState.activeBaselineRawRowsByID = [:]
        workbenchState.activeBaselineHierarchy = nil; workbenchState.currentDiff = nil
        workbenchState.filterChangedRowsOnly = false; workbenchState.externalMountPath = nil
    }

    private func rebuildDerivedState() {
        overlayContext = workbenchState.buildOverlayContext()
        barState = BaselineComparisonBarState(
            baselineCount: workbenchState.availableBaselines.count,
            isComparing: workbenchState.isComparing,
            activeBaselineID: workbenchState.activeBaselineID,
            activeBaselineTitle: workbenchState.activeBaselineTitle,
            summary: workbenchState.summary,
            filterChangedRowsOnly: workbenchState.filterChangedRowsOnly,
            showRemovedGhostRows: workbenchState.showRemovedGhostRows,
            externalMountLabel: workbenchState.externalMountPath,
            items: workbenchState.availableBaselines.map { BaselineDrawerItem(record: $0, isActive: $0.id == workbenchState.activeBaselineID) },
            recommendedGitTagCommand: lastGitTagSuggestion?.command
        )
        overlayRevision &+= 1
    }
}
#endif
