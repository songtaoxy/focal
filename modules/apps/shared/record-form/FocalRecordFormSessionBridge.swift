import Combine
import FocalVaultBridge
import Foundation
import MTableFormUI
import MTableKernel
import MTableWorkbench
import Observation
import VellumKernel
import VellumLite

/// Cross-platform single-record form bridge connecting `MTableKernel`, `MTableWorkbenchSession`,
/// `MTableRecordFormModel`, `VaultSyncCoordinator`, and lossless `VellumLiteDocumentSession`.
@MainActor
final class FocalRecordFormSessionBridge: ObservableObject {
    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()

    @Published var profile: FocalRecordFormProfile = .lightList
    @Published private(set) var formModel: MTableRecordFormModel?
    @Published private(set) var sourceState: FocalRecordFormSourceState = .headless
    @Published private(set) var currentStatus: FocalRecordFormStatusOption = .todo
    @Published private(set) var primaryTitle: String = "未命名记录"
    @Published var bodySession = VellumLiteDocumentSession(markdown: "", foldPolicy: .hideTopYAMLBlock)
    @Published private(set) var isBodyDirty = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSyncingBack = false
    @Published private(set) var lastSyncBanner: String?
    @Published private(set) var lastError: String?

    private(set) var rowID: RowID?
    private(set) var vaultRootURL: URL?
    private var coordinator: VaultSyncCoordinator?
    private var lastSyncedCells: [ColumnID: String] = [:]
    private var lastSyncedFrontmatterBytes: [UInt8] = []
    private var lastSyncedHasBOM = false
    private var lastSavedVisibleBytes: [UInt8] = []
    private var isApplyingInternalUpdate = false
    private var isObservingModel = false
    private var autoSaveTask: Task<Void, Never>?
    private var onDidSyncRow: ((RowID, MTableToMDWriteResult?) async -> Void)?

    func attach(
        rowID: RowID,
        coordinator: VaultSyncCoordinator,
        profile: FocalRecordFormProfile = .lightList,
        onDidSyncRow: ((RowID, MTableToMDWriteResult?) async -> Void)? = nil
    ) async {
        autoSaveTask?.cancel()
        self.rowID = rowID; self.coordinator = coordinator; self.vaultRootURL = await coordinator.vaultRootURL
        self.profile = profile; self.onDidSyncRow = onDidSyncRow
        isLoading = true; lastError = nil; lastSyncBanner = nil
        defer { isLoading = false }

        let snap = await coordinator.store.snapshot
        guard let target = LegacyPackageReader.snapshotRows(snap).first(where: { $0.id == rowID }) else {
            formModel = nil; sourceState = .headless; lastError = "未找到记录：\(rowID.rawValue)"; return
        }
        let schema = FocalMTableSchemaBootstrap.tasksSchema
        let rev = snap.token.revision
        let base = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.tasksDatasetID, generation: rev, schema: schema, rows: [(id: target.id, rawCells: target.rawCells)])
        let token = SnapshotToken(datasetID: FocalMTableIdentifiers.tasksDatasetID, revision: rev, baseGeneration: rev, deltaVersion: 0)
        let wb = MTableWorkbenchSession(tableID: FocalMTableIdentifiers.primaryTableID, initialSnapshot: DatasetSnapshot(base: base, schema: schema, token: token), capabilities: .inlineEmbedded)
        let model = MTableRecordFormModel(rowID: rowID, session: wb, statusColumnID: FocalMTableColumns.status, visibleColumnIDs: profile.visibleColumnIDs)
        isApplyingInternalUpdate = true
        await model.reload(visibleColumnIDs: profile.visibleColumnIDs)
        formModel = model; lastSyncedCells = model.originalValuesByColumn
        syncHeaderFields(from: model.originalValuesByColumn)
        isApplyingInternalUpdate = false
        armModelObservation()
        await refreshSourceState(reloadBody: true)
    }

    func switchProfile(_ next: FocalRecordFormProfile) {
        guard profile != next else { return }
        profile = next; formModel?.setVisibleColumnFilter(next.visibleColumnIDs)
    }

    func selectStatus(_ status: FocalRecordFormStatusOption) async {
        guard let model = formModel else { return }
        currentStatus = status; isApplyingInternalUpdate = true
        var updates: [ColumnID: String?] = [FocalMTableColumns.status: status.rawValue]
        _ = await model.commitField(FocalMTableColumns.status, rawValue: status.rawValue)
        if status == .done {
            let nowISO = Self.isoFormatter.string(from: Date())
            updates[FocalMTableColumns.progress] = "100"; updates[FocalMTableColumns.doneAt] = nowISO
            _ = await model.commitField(FocalMTableColumns.progress, rawValue: "100")
            _ = await model.commitField(FocalMTableColumns.doneAt, rawValue: nowISO)
        } else {
            if model.valuesByColumn[FocalMTableColumns.progress] == "100" {
                updates[FocalMTableColumns.progress] = "0"
                _ = await model.commitField(FocalMTableColumns.progress, rawValue: "0")
            }
            updates[FocalMTableColumns.doneAt] = nil
            _ = await model.commitField(FocalMTableColumns.doneAt, rawValue: "")
        }
        lastSyncedCells = model.originalValuesByColumn; isApplyingInternalUpdate = false
        await persistUpdates(updates)
    }

    func commitDirtyAndSync() async {
        if let model = formModel, model.hasDirtyChanges { _ = await model.commitDirtyFields() }
        await syncPendingModelChanges()
        if isBodyDirty { _ = saveBodyPreservingFrontmatter() }
    }

    func handleBodyCommit(_ updated: VellumLiteDocumentSession) {
        bodySession = updated
        isBodyDirty = updated.visibleUTF8Bytes != lastSavedVisibleBytes
        guard isBodyDirty else { return }
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self, self.isBodyDirty else { return }
            _ = self.saveBodyPreservingFrontmatter()
        }
    }

    @discardableResult
    func saveBodyPreservingFrontmatter() -> Bool {
        autoSaveTask?.cancel()
        guard let fileURL = sourceState.resolvedURL else { return false }
        do {
            if let diskData = try? Data(contentsOf: fileURL) {
                let probe = VellumLiteDocumentSession(rawFileBytes: Array(diskData), foldPolicy: .hideTopYAMLBlock)
                if probe.frontmatterBytes != lastSyncedFrontmatterBytes {
                    _ = bodySession.refreshFrontmatter(rawFrontmatterBytes: probe.frontmatterBytes)
                    lastSyncedFrontmatterBytes = bodySession.frontmatterBytes
                }
                lastSyncedHasBOM = probe.hasUTF8BOM
            }
            let bom: [UInt8] = lastSyncedHasBOM ? [0xEF, 0xBB, 0xBF] : []
            let bytes = bodySession.foldPolicy.hidesTopYAMLBlock ? (lastSyncedFrontmatterBytes + bodySession.visibleUTF8Bytes) : bodySession.sourceBuffer.utf8Bytes
            try Data(bom + bytes).write(to: fileURL, options: .atomic)
            lastSavedVisibleBytes = bodySession.visibleUTF8Bytes; isBodyDirty = false
            lastSyncBanner = "已保存正文（YAML 头无损保留）"; lastError = nil
            return true
        } catch {
            lastError = "保存正文失败：\(error.localizedDescription)"; return false
        }
    }

    /// Lazily creates a `.md` file with v4 YAML frontmatter for a headless todo or missing link.
    @discardableResult
    func ensureSourceMarkdownFile() async -> URL? {
        guard let rowID, let coordinator else { return nil }
        let stdRoot = (await coordinator.vaultRootURL).standardizedFileURL
        let snap = await coordinator.store.snapshot
        var rawCells = LegacyPackageReader.snapshotRows(snap).first(where: { $0.id == rowID })?.rawCells ?? [:]
        for (colID, value) in lastSyncedCells where rawCells[colID] == nil && !value.isEmpty { rawCells[colID] = value }
        let existingRel = (rawCells[FocalMTableColumns.sourceMD] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let relPath = existingRel.isEmpty ? FocalRecordFormYAMLBuilder.suggestedRelativePath(rowID: rowID, rawCells: rawCells) : existingRel
        let targetURL = stdRoot.appendingPathComponent(relPath).standardizedFileURL
        guard targetURL.path.hasPrefix(stdRoot.path + "/") else {
            lastError = "已拦截越界路径：\(relPath)"; return nil
        }
        do {
            try FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: targetURL.path) {
                try Data(FocalRecordFormYAMLBuilder.makeInitialMarkdown(rowID: rowID, rawCells: rawCells).utf8).write(to: targetURL, options: .atomic)
            }
            if existingRel != relPath {
                _ = try await coordinator.applyMTableEdit(rowID: rowID, updates: [FocalMTableColumns.sourceMD: relPath], writeBackImmediately: true)
                isApplyingInternalUpdate = true
                _ = await formModel?.commitField(FocalMTableColumns.sourceMD, rawValue: relPath)
                if let model = formModel { lastSyncedCells = model.originalValuesByColumn }
                isApplyingInternalUpdate = false
            }
            await refreshSourceState(reloadBody: true)
            lastSyncBanner = "已创建原文：\(targetURL.lastPathComponent)"; lastError = nil
            return targetURL
        } catch {
            lastError = "创建原文失败：\(error.localizedDescription)"; return nil
        }
    }

    func refreshSourceState(reloadBody: Bool = false) async {
        guard let rowID, let coordinator else { return }
        do {
            let next = FocalRecordFormSourceState.from(try await coordinator.resolveAndHealPath(forRowID: rowID))
            let becameReady = !sourceState.canEditBody && next.canEditBody
            sourceState = next
            if let url = next.resolvedURL {
                reloadBody || becameReady ? loadBodyFile(url) : refreshFrontmatterFromDisk(url)
            } else if reloadBody {
                bodySession = VellumLiteDocumentSession(markdown: "", foldPolicy: .hideTopYAMLBlock)
                lastSyncedFrontmatterBytes = []; lastSavedVisibleBytes = []; isBodyDirty = false
            }
        } catch {
            lastError = "解析原文路径失败：\(error.localizedDescription)"
        }
    }

    private func armModelObservation() {
        guard !isObservingModel, formModel != nil else { return }
        isObservingModel = true
        withObservationTracking { _ = formModel?.snapshot?.token.revision } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isObservingModel = false
                if !self.isApplyingInternalUpdate { await self.syncPendingModelChanges() }
                self.armModelObservation()
            }
        }
    }

    private func syncPendingModelChanges() async {
        guard let model = formModel else { return }
        let current = model.originalValuesByColumn
        var updates: [ColumnID: String?] = [:]
        for (colID, nextVal) in current where lastSyncedCells[colID] != nextVal { updates[colID] = nextVal.isEmpty ? nil : nextVal }
        guard !updates.isEmpty else { return }
        lastSyncedCells = current; syncHeaderFields(from: current)
        await persistUpdates(updates)
    }

    private func persistUpdates(_ updates: [ColumnID: String?]) async {
        guard let rowID, let coordinator else { return }
        isSyncingBack = true; defer { isSyncingBack = false }
        do {
            let result = try await coordinator.applyMTableEdit(rowID: rowID, updates: updates, writeBackImmediately: true)
            lastSyncBanner = switch result {
            case .written(_, let rel, _): "已同步 YAML 头：\(rel)"
            case .unchanged: "已更新表格记录"
            case .skippedNoSourceFile: "已保存（无关联 .md）"
            case .deferredICloudPlaceholder: "原文云端同步中，已入队待回写"
            case .deferredMissingFile: "原文暂未就绪，已入队待回写"
            }
            if let url = sourceState.resolvedURL { refreshFrontmatterFromDisk(url) }
            if updates[FocalMTableColumns.sourceMD] != nil { await refreshSourceState(reloadBody: true) }
            await onDidSyncRow?(rowID, result); lastError = nil
        } catch {
            lastError = "写回 YAML 失败：\(error.localizedDescription)"
        }
    }

    private func syncHeaderFields(from cells: [ColumnID: String]) {
        currentStatus = FocalRecordFormStatusOption.resolve(cells[FocalMTableColumns.status])
        let title = cells[FocalMTableColumns.title]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        primaryTitle = title.isEmpty ? "未命名记录" : title
    }

    private func loadBodyFile(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        let loaded = VellumLiteDocumentSession(rawFileBytes: Array(data), foldPolicy: .hideTopYAMLBlock)
        bodySession = loaded; lastSyncedFrontmatterBytes = loaded.frontmatterBytes
        lastSyncedHasBOM = loaded.hasUTF8BOM; lastSavedVisibleBytes = loaded.visibleUTF8Bytes; isBodyDirty = false
    }

    private func refreshFrontmatterFromDisk(_ url: URL) {
        guard let diskData = try? Data(contentsOf: url) else { return }
        let probe = VellumLiteDocumentSession(rawFileBytes: Array(diskData), foldPolicy: .hideTopYAMLBlock)
        guard probe.frontmatterBytes != lastSyncedFrontmatterBytes || probe.hasUTF8BOM != lastSyncedHasBOM else { return }
        if bodySession.refreshFrontmatter(rawFrontmatterBytes: probe.frontmatterBytes) {
            lastSyncedFrontmatterBytes = bodySession.frontmatterBytes; lastSyncedHasBOM = probe.hasUTF8BOM
        }
    }
}
