import Foundation
import MTableKernel

/// Summary of an idempotent schema, sub-table & preset-view migration applied to an existing `focal.mtable`.
public struct FocalMTableSchemaMigrationReport: Sendable, Equatable {
    public let addedColumnIDs: [ColumnID]
    public let upgradedReferenceColumnIDs: [ColumnID]
    public let addedTableIDs: [String]
    public let didUpdateViews: Bool

    public var didMutate: Bool {
        !addedColumnIDs.isEmpty || !upgradedReferenceColumnIDs.isEmpty || !addedTableIDs.isEmpty || didUpdateViews
    }

    public init(
        addedColumnIDs: [ColumnID] = [],
        upgradedReferenceColumnIDs: [ColumnID] = [],
        addedTableIDs: [String] = [],
        didUpdateViews: Bool = false
    ) {
        self.addedColumnIDs = addedColumnIDs
        self.upgradedReferenceColumnIDs = upgradedReferenceColumnIDs
        self.addedTableIDs = addedTableIDs
        self.didUpdateViews = didUpdateViews
    }
}

extension FocalMTableSchemaBootstrap {
    /// Idempotently appends missing L1/L2 task columns, upgrades legacy `.text` people columns
    /// to `.reference(tbl_contacts)`, ensures `tbl_contacts` exists, and updates preset view column
    /// lists on an existing `focal.mtable` without rewriting row TSV data or dropping custom columns.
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

        let initialCatalog = try PackageMultiTableStore.loadCatalog(at: packageURL, policy: storagePolicy)
        let needsContactsTable = !initialCatalog.tables.contains { $0.id == FocalMTableIdentifiers.contactsTableID }
        let initialUpgrade = buildUpgradedTaskSchema(from: initial.snapshot.schema)
        let initialViews = mergedTaskViews(initial.views)
        if !needsContactsTable && initialUpgrade.addedIDs.isEmpty && initialUpgrade.upgradedRefIDs.isEmpty && !initialViews.didChange {
            return FocalMTableSchemaMigrationReport()
        }

        var addedTableIDs: [String] = []
        if needsContactsTable {
            // Execute outside primary PackageFileLock because addTable acquires its own exclusive lock.
            _ = try PackageMultiTableStore.addTable(
                title: "通讯录",
                tableID: FocalMTableIdentifiers.contactsTableID,
                datasetID: FocalMTableIdentifiers.contactsDatasetID,
                schema: contactsSchema,
                rows: [],
                views: contactsDefaultViews,
                to: packageURL,
                policy: storagePolicy
            )
            addedTableIDs.append(FocalMTableIdentifiers.contactsTableID)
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
            return FocalMTableSchemaMigrationReport(addedTableIDs: addedTableIDs)
        }

        let upgrade = buildUpgradedTaskSchema(from: loaded.snapshot.schema)
        let viewMerge = mergedTaskViews(loaded.views)
        if upgrade.addedIDs.isEmpty && upgrade.upgradedRefIDs.isEmpty && !viewMerge.didChange {
            return FocalMTableSchemaMigrationReport(addedTableIDs: addedTableIDs)
        }

        let sync = storagePolicy.requiresFullSync
        if !upgrade.addedIDs.isEmpty || !upgrade.upgradedRefIDs.isEmpty {
            let nextSeq = versionToken.lastCommittedSeq &+ 1
            let frame = try WALFrame.make(
                datasetID: manifest.datasetID,
                journalID: manifest.journalID,
                seq: nextSeq,
                operation: .updateSchema(schema: upgrade.schema),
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
            addedColumnIDs: upgrade.addedIDs,
            upgradedReferenceColumnIDs: upgrade.upgradedRefIDs,
            addedTableIDs: addedTableIDs,
            didUpdateViews: viewMerge.didChange
        )
    }

    private static func buildUpgradedTaskSchema(
        from existing: TableSchema
    ) -> (schema: TableSchema, addedIDs: [ColumnID], upgradedRefIDs: [ColumnID]) {
        let existingIDs = Set(existing.columns.map(\.id))
        var upgradedRefIDs: [ColumnID] = []
        let transformed = existing.columns.map { column -> ColumnDefinition in
            guard FocalMTableColumns.peopleSingleColumns.contains(column.id),
                  column.typeID == .text else {
                return column
            }
            upgradedRefIDs.append(column.id)
            return column
                .withType(.reference)
                .withReferenceConfig(
                    tableID: FocalMTableIdentifiers.contactsTableID,
                    titleColumnID: FocalMTableColumns.contactName
                )
        }
        let missing = tasksSchema.columns.filter { !existingIDs.contains($0.id) }
        return (TableSchema(columns: transformed + missing), missing.map(\.id), upgradedRefIDs)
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
