#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Main-actor facade managing the rebuildable `PackageThinGraphIndex` SQLite sidecar
/// in the host user Caches directory (strictly outside `focal.mtable`).
@MainActor
final class FocalMacGraphIndexService {
    let locationPolicy: SidecarLocationPolicy
    private(set) var activePackageURL: URL?
    private(set) var activeDatabaseURL: URL?
    private(set) var lastReport: GraphSyncReport?
    private(set) var lastError: String?
    private var index: PackageThinGraphIndex?

    init(locationPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy()) {
        self.locationPolicy = locationPolicy
    }

    static func cacheDatabaseURL(
        for packageURL: URL,
        locationPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy()
    ) -> URL {
        PackageThinGraphIndex.defaultCacheDatabaseURL(for: packageURL, locationPolicy: locationPolicy)
    }

    static func tableID(from target: ReferenceTarget) -> String {
        target.objectType.hasPrefix("table:")
            ? String(target.objectType.dropFirst("table:".count))
            : target.objectType
    }

    @discardableResult
    func openAndSync(
        packageURL: URL,
        titleColumnOverrides: [String: ColumnID] = [:],
        forceRebuild: Bool = false
    ) -> GraphSyncReport? {
        let stdPkg = packageURL.standardizedFileURL
        let dbURL = Self.cacheDatabaseURL(for: stdPkg, locationPolicy: locationPolicy)
        if activePackageURL != stdPkg || activeDatabaseURL != dbURL {
            index?.close()
            index = nil
        }
        do {
            let result = try PackageThinGraphIndex.openAndSync(
                packageURL: stdPkg,
                locationPolicy: locationPolicy,
                titleColumnOverrides: titleColumnOverrides,
                forceRebuild: forceRebuild
            )
            index = result.index
            activePackageURL = stdPkg
            activeDatabaseURL = dbURL
            lastReport = result.report
            lastError = nil
            return result.report
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func reset() {
        index?.close()
        index = nil
        activePackageURL = nil
        activeDatabaseURL = nil
        lastReport = nil
        lastError = nil
    }

    @discardableResult
    func syncSingleTable(
        tableID: String,
        packageURL: URL? = nil,
        titleColumnID: ColumnID? = nil,
        forceRebuild: Bool = false
    ) -> Bool {
        let targetPkg = (packageURL ?? activePackageURL)?.standardizedFileURL
        guard let targetPkg else { return false }
        if index == nil || activePackageURL != targetPkg {
            let overrides = titleColumnID.map { [tableID: $0] } ?? [:]
            return openAndSync(packageURL: targetPkg, titleColumnOverrides: overrides, forceRebuild: forceRebuild) != nil
        }
        guard let index else { return false }
        do {
            let updated = try index.syncSingleTable(
                tableID: tableID,
                in: targetPkg,
                titleColumnID: titleColumnID,
                forceRebuild: forceRebuild
            )
            lastError = nil
            return updated
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func resolveTitle(tableID: String, rowID: RowID) -> String? {
        guard let index else { return nil }
        return try? index.title(tableID: tableID, rowID: rowID)
    }

    func resolveTitles(tableID: String) -> [String: String] {
        guard let index else { return [:] }
        return (try? index.titles(forTableID: tableID)) ?? [:]
    }

    func resolveTitle(for target: ReferenceTarget) -> String? {
        let targetTableID = Self.tableID(from: target)
        guard !targetTableID.isEmpty, !target.objectID.isEmpty else { return nil }
        return resolveTitle(tableID: targetTableID, rowID: RowID(target.objectID))
    }

    func searchEntities(query: String, tableID: String? = nil, limit: Int = 50) -> [IndexedEntityTitle] {
        guard let index else { return [] }
        return (try? index.searchEntities(query: query, tableID: tableID, limit: limit)) ?? []
    }

    func backlinks(toTableID tableID: String, rowID: RowID) -> [IndexedRelationEdge] {
        guard let index else { return [] }
        return (try? index.backlinks(toTableID: tableID, rowID: rowID)) ?? []
    }

    func backlinks(forCanonicalID canonicalID: String) -> [IndexedRelationEdge] {
        guard let index else { return [] }
        return (try? index.backlinks(forCanonicalID: canonicalID)) ?? []
    }

    func outgoingEdges(fromTableID tableID: String, rowID: RowID) -> [IndexedRelationEdge] {
        guard let index else { return [] }
        return (try? index.outgoingEdges(fromTableID: tableID, rowID: rowID)) ?? []
    }

    func incomingReferenceCount(toTableID tableID: String, rowID: RowID) -> Int {
        guard let index else { return 0 }
        return (try? index.incomingReferenceCount(toTableID: tableID, rowID: rowID)) ?? 0
    }

    func isRowReferenced(tableID: String, rowID: RowID) -> Bool {
        incomingReferenceCount(toTableID: tableID, rowID: rowID) > 0
    }

    func availableReferenceTargets(
        in tableID: String,
        titleColumnID: ColumnID? = nil,
        query: String = "",
        limit: Int = 10_000,
        policy: StoragePolicyConfig = .default
    ) throws -> [ReferenceTarget] {
        guard let pkgURL = activePackageURL else { return [] }
        if let index,
           let watermark = try? index.watermark(forTableID: tableID),
           titleColumnID == nil || watermark.titleColumnID == titleColumnID,
           let entities = try? index.searchEntities(query: query, tableID: tableID, limit: limit) {
            let workspaceID = pkgURL.standardizedFileURL.lastPathComponent
            return entities.map { entity in
                ReferenceTarget(
                    providerID: "mtable.package",
                    workspaceID: workspaceID,
                    objectType: entity.objectType.isEmpty ? "table:\(entity.tableID)" : entity.objectType,
                    objectID: entity.rowID.rawValue,
                    fallbackTitle: entity.title
                )
            }
        }
        return try PackageMultiTableStore.referenceTargets(
            in: pkgURL,
            tableID: tableID,
            titleColumnID: titleColumnID,
            policy: policy
        )
    }
}

@MainActor
extension FocalMacMTableSessionController {
    func syncGraphIndex(forceRebuild: Bool = false) {
        guard let pkgURL = activePackageURL else { graphIndexService.reset(); return }
        graphIndexService.openAndSync(packageURL: pkgURL, forceRebuild: forceRebuild)
    }

    func syncGraphIndexTable(_ tableID: String, titleColumnID: ColumnID? = nil, forceRebuild: Bool = false) {
        guard let pkgURL = activePackageURL else { return }
        graphIndexService.syncSingleTable(
            tableID: tableID,
            packageURL: pkgURL,
            titleColumnID: titleColumnID,
            forceRebuild: forceRebuild
        )
    }

    func resolveReferenceTitle(for target: ReferenceTarget) -> String? {
        graphIndexService.resolveTitle(for: target)
    }

    func backlinks(toTableID tableID: String, rowID: RowID) -> [IndexedRelationEdge] {
        graphIndexService.backlinks(toTableID: tableID, rowID: rowID)
    }

    func incomingReferenceCount(toTableID tableID: String, rowID: RowID) -> Int {
        graphIndexService.incomingReferenceCount(toTableID: tableID, rowID: rowID)
    }

    func isRowReferenced(tableID: String, rowID: RowID) -> Bool {
        graphIndexService.isRowReferenced(tableID: tableID, rowID: rowID)
    }

    @discardableResult
    func configureReferenceColumn(
        tableID: String,
        columnID: ColumnID,
        targetTableID: String?,
        titleColumnID: ColumnID?
    ) async -> Bool {
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard snap.schema.column(id: columnID) != nil else {
            errorMessage = "未找到字段：\(columnID.rawValue)"
            return false
        }
        let nextColumns = snap.schema.columns.map { col in
            col.id == columnID
                ? col.withReferenceConfig(tableID: targetTableID, titleColumnID: titleColumnID)
                : col
        }
        do {
            _ = try await store.appendAndCommit(operation: .updateSchema(schema: TableSchema(columns: nextColumns)))
            await reloadTable(tableID: tableID, store: store)
            syncGraphIndexTable(tableID)
            lastSyncNote = "已更新关联字段配置"
            return true
        } catch {
            errorMessage = "配置关联字段失败：\(error.localizedDescription)"
            return false
        }
    }
}
#endif
