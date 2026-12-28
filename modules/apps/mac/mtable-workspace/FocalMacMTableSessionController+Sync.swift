#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Sync, store reload, drop ingestion, and vault-relative path helpers for `FocalMacMTableSessionController`.
@MainActor
extension FocalMacMTableSessionController {
    var activeSyncCoordinator: VaultSyncCoordinator? { syncCoordinator }

    func attach(vaultRootPath: String?) async {
        guard let rawPath = vaultRootPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPath.isEmpty else {
            FocalMacVaultCaptureBridge.shared.unbind(controller: self)
            syncCoordinator = nil
            activeVaultRootURL = nil
            baseRows = []
            graphIndexService.reset()
            workbenchController.reset(tasksMode: mode, tasksSchema: FocalMTableSchemaBootstrap.tasksSchema)
            resetSheetCatalogState()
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
            tableStores[FocalMTableIdentifiers.primaryTableID] = await coord.store
            FocalMacVaultCaptureBridge.shared.bind(controller: self)
            let report = try await coord.ingestMarkdownChanges()
            let snap = await coord.store.snapshot
            baseRows = LegacyPackageReader.snapshotRows(snap)
            sourceRevision = snap.token.revision
            recordPrimarySheetState(snapshot: snap, rows: baseRows, sourceRevision: sourceRevision)
            await loadSheetCatalog(vaultRootURL: nextURL)
            workbenchController.attach(packageURL: activePackageURL, initialTasksMode: mode, tasksSchema: FocalMTableSchemaBootstrap.tasksSchema)
            syncGraphIndex()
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
            errorMessage = "拖入同步失败：\(FocalMacGroupRowSupport.formatError(error))"
        }
        isSyncing = false
    }

    func applyUpdates(rowID: RowID, updates: [ColumnID: String?]) async {
        guard let coord = syncCoordinator else { return }
        do {
            _ = try await coord.applyMTableEdit(rowID: rowID, updates: updates, writeBackImmediately: true)
            await reloadFromStore(coord)
        } catch {
            errorMessage = "写回失败：\(FocalMacGroupRowSupport.formatError(error))"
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
            tableStores[FocalMTableIdentifiers.primaryTableID] = await coord.store
            await reloadFromStore(coord)
            await loadSheetCatalog(vaultRootURL: vaultURL, forceReopen: true)
            syncGraphIndex()
            lastSyncNote = note
        } catch {
            errorMessage = "重开 focal.mtable 失败：\(error.localizedDescription)"
        }
    }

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

    func reloadFromStore(_ coord: VaultSyncCoordinator) async {
        let store = await coord.store
        tableStores[FocalMTableIdentifiers.primaryTableID] = store
        let snap = await store.snapshot
        baseRows = LegacyPackageReader.snapshotRows(snap)
        sourceRevision = snap.token.revision
        recordPrimarySheetState(snapshot: snap, rows: baseRows, sourceRevision: sourceRevision)
        syncGraphIndexTable(FocalMTableIdentifiers.primaryTableID)
        rebuildProjection()
    }

    func relativeOrNormalizedPath(for url: URL, vaultRoot: URL) -> String {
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
