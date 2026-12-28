import Foundation
import MTableKernel

/// Summary of an idempotent schema & preset-view migration applied to an existing `focal.mtable`.
public struct FocalMTableSchemaMigrationReport: Sendable, Equatable {
    public let addedColumnIDs: [ColumnID]
    public let didUpdateViews: Bool

    public var didMutate: Bool { !addedColumnIDs.isEmpty || didUpdateViews }

    public init(addedColumnIDs: [ColumnID] = [], didUpdateViews: Bool = false) {
        self.addedColumnIDs = addedColumnIDs
        self.didUpdateViews = didUpdateViews
    }
}

extension FocalMTableSchemaBootstrap {
    /// Idempotently appends missing L1/L2 task columns and updates preset view column lists
    /// on an existing `focal.mtable` without rewriting row TSV data or dropping custom columns.
    @discardableResult
    public static func migrateExistingPackageIfNeeded(
        at packageURL: URL,
        storagePolicy: StoragePolicyConfig = .default
    ) throws -> FocalMTableSchemaMigrationReport {
        let initial = try LegacyPackageReader.load(at: packageURL, policy: storagePolicy)
        guard initial.formatKind == .nativeV1,
              !initial.isReadOnly,
              initial.quarantinedTailBytes == nil,
              let initialManifest = initial.manifest,
              initialManifest.datasetID == FocalMTableIdentifiers.tasksDatasetID else {
            return FocalMTableSchemaMigrationReport()
        }

        let initialMissing = missingTaskColumns(in: initial.snapshot.schema)
        let initialViews = mergedTaskViews(initial.views)
        if initialMissing.isEmpty && !initialViews.didChange {
            return FocalMTableSchemaMigrationReport()
        }

        let lock = try PackageFileLock(packageURL: packageURL, exclusive: true)
        defer { lock.release() }

        let loaded = try LegacyPackageReader.load(at: packageURL, policy: storagePolicy)
        guard loaded.formatKind == .nativeV1,
              !loaded.isReadOnly,
              loaded.quarantinedTailBytes == nil,
              let manifest = loaded.manifest,
              let versionToken = loaded.versionToken,
              manifest.datasetID == FocalMTableIdentifiers.tasksDatasetID else {
            return FocalMTableSchemaMigrationReport()
        }

        let missing = missingTaskColumns(in: loaded.snapshot.schema)
        let viewMerge = mergedTaskViews(loaded.views)
        if missing.isEmpty && !viewMerge.didChange {
            return FocalMTableSchemaMigrationReport()
        }

        let sync = storagePolicy.requiresFullSync
        if !missing.isEmpty {
            let nextSchema = TableSchema(columns: loaded.snapshot.schema.columns + missing)
            let nextSeq = versionToken.lastCommittedSeq &+ 1
            let frame = try WALFrame.make(
                datasetID: manifest.datasetID,
                journalID: manifest.journalID,
                seq: nextSeq,
                operation: .updateSchema(schema: nextSchema),
                committed: true
            )
            let journalURL = try PackagePathValidator.resolveSafeURL(
                relativePath: manifest.journalRelativePath,
                inside: packageURL
            )
            try PackageFileIO.appendWALFrame(try WALCodec.encodeFrameLine(frame), to: journalURL, sync: sync)
        }

        if viewMerge.didChange {
            let nextRev = max(manifest.revision, loaded.snapshot.token.revision) &+ 1
            let viewRel = "generations/g\(manifest.generation)/views/grid_r\(nextRev).json"
            let viewURL = try PackagePathValidator.resolveSafeURL(relativePath: viewRel, inside: packageURL)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let viewData = try encoder.encode(PackageViewDocument(views: viewMerge.views))
            try PackageFileIO.writeData(viewData, to: viewURL, sync: sync)
            if sync { try PackageFileIO.fsyncDirectory(at: viewURL.deletingLastPathComponent()) }

            var digests = manifest.digests
            digests[viewRel] = SourceCoordinateMapper.sha256Hex(of: viewData)
            let nextManifest = PackageManifest(
                formatVersion: manifest.formatVersion,
                requiredFeatures: manifest.requiredFeatures,
                datasetID: manifest.datasetID,
                generation: manifest.generation,
                revision: nextRev,
                checkpointSeq: manifest.checkpointSeq,
                schemaRef: manifest.schemaRef,
                dataRefs: manifest.dataRefs,
                viewRefs: [viewRel],
                hierarchyRef: manifest.hierarchyRef,
                journalID: manifest.journalID,
                rowCount: manifest.rowCount,
                digests: digests
            )
            try nextManifest.validateStructure(packageRoot: packageURL)
            try PackageFileIO.atomicReplace(
                data: try encoder.encode(nextManifest),
                destination: packageURL.appendingPathComponent("manifest.json"),
                sync: sync
            )
        }

        return FocalMTableSchemaMigrationReport(
            addedColumnIDs: missing.map(\.id),
            didUpdateViews: viewMerge.didChange
        )
    }

    private static func missingTaskColumns(in schema: TableSchema) -> [ColumnDefinition] {
        let existingIDs = Set(schema.columns.map(\.id))
        return tasksSchema.columns.filter { !existingIDs.contains($0.id) }
    }

    private static func mergedTaskViews(_ views: [TableViewConfig]) -> (views: [TableViewConfig], didChange: Bool) {
        let targetOrder = FocalMTableColumns.projectEngineeringOrder
        var didChange = false
        let updated = views.map { view -> TableViewConfig in
            if view.id == FocalMTableIdentifiers.projectEngineeringViewID {
                let nextVisible = appendingMissing(targetOrder, to: view.visibleColumnIDs)
                let nextOrder = appendingMissing(targetOrder, to: view.columnOrder)
                if nextVisible == view.visibleColumnIDs && nextOrder == view.columnOrder {
                    return view
                }
                didChange = true
                return TableViewConfig(
                    id: view.id, datasetID: view.datasetID, name: view.name, kind: view.kind,
                    visibleColumnIDs: nextVisible, columnOrder: nextOrder,
                    columnWidths: view.columnWidths, frozenColumnCount: view.frozenColumnCount,
                    frozenRowCount: view.frozenRowCount
                )
            }
            if view.id == FocalMTableIdentifiers.lightListViewID {
                let nextOrder = appendingMissing(targetOrder, to: view.columnOrder)
                if nextOrder == view.columnOrder { return view }
                didChange = true
                return TableViewConfig(
                    id: view.id, datasetID: view.datasetID, name: view.name, kind: view.kind,
                    visibleColumnIDs: view.visibleColumnIDs, columnOrder: nextOrder,
                    columnWidths: view.columnWidths, frozenColumnCount: view.frozenColumnCount,
                    frozenRowCount: view.frozenRowCount
                )
            }
            return view
        }
        return (updated, didChange)
    }

    private static func appendingMissing(_ additions: [ColumnID], to existing: [ColumnID]) -> [ColumnID] {
        var seen = Set(existing)
        var result = existing
        for id in additions where seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }
}
