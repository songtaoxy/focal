#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableSurface

/// Pure projection builder computing tree DFS ordering, `HierarchyTreeRenderContext`,
/// and `parent_id`-weighted progress rollups without mutating underlying `PackageStore`.
enum FocalMacMTableProjectionBuilder {
    struct Output {
        let snapshot: DatasetSnapshot
        let hierarchyContext: HierarchyTreeRenderContext
        let summary: FocalWeightedProgressSummary
        let childIDsByParent: [RowID: [RowID]]
        let usesTextFallbackForUID: Bool
        var groupHeadersByRowIndex: [Int: GridGroupHeaderInfo] = [:]
        var groupCounts: [(label: String, count: Int)] = []
        var matchedRowCount: Int = 0
        var sortSummary: String = "未排序"
    }

    private static let crockfordChars = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZabcdefghjkmnpqrstvwxyz".unicodeScalars)

    static func isLegacyCrockfordID(_ raw: String) -> Bool {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count == 6 && clean.unicodeScalars.allSatisfy { crockfordChars.contains($0) }
    }

    static func isRecognizedUID(_ raw: String) -> Bool {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return EntityAndPathFieldCodec.parseUniqueIDComponents(clean) != nil || isLegacyCrockfordID(clean)
    }

    static func build(
        rows: [(id: RowID, rawCells: [ColumnID: String?])],
        mode: FocalMacComplexityMode,
        collapsedRowIDs: Set<RowID>,
        revision: UInt64
    ) -> Output {
        var rowByID: [RowID: (id: RowID, rawCells: [ColumnID: String?])] = [:]
        var idByUID: [String: RowID] = [:]
        for row in rows {
            rowByID[row.id] = row
            idByUID[row.id.rawValue] = row.id
            if let uid = nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) {
                idByUID[uid] = row.id
            }
        }

        var parentByRow: [RowID: RowID] = [:]
        var childrenByParent: [RowID: [RowID]] = [:]
        var roots: [RowID] = []
        for row in rows {
            let rawParent = nonEmpty(row.rawCells[FocalMTableColumns.parentID] ?? nil)
            if let rawParent, let parentID = idByUID[rawParent], parentID != row.id {
                parentByRow[row.id] = parentID
                childrenByParent[parentID, default: []].append(row.id)
            } else {
                roots.append(row.id)
            }
        }

        var rolledProgress: [RowID: Double] = [:]
        var visiting: Set<RowID> = []
        func computeProgress(for rowID: RowID) -> Double? {
            if let cached = rolledProgress[rowID] { return cached }
            guard visiting.insert(rowID).inserted else { return nil }
            defer { visiting.remove(rowID) }
            guard let row = rowByID[rowID] else { return nil }
            let status = (nonEmpty(row.rawCells[FocalMTableColumns.status] ?? nil) ?? "todo").lowercased()
            let children = childrenByParent[rowID] ?? []
            if !children.isEmpty {
                var weightedSum = 0.0
                var weightTotal = 0.0
                for childID in children {
                    guard let childProgress = computeProgress(for: childID) else { continue }
                    let w = positiveWeight(rowByID[childID]?.rawCells[FocalMTableColumns.weight] ?? nil)
                    weightedSum += childProgress * w
                    weightTotal += w
                }
                if weightTotal > 0 {
                    let value = weightedSum / weightTotal
                    rolledProgress[rowID] = value
                    return value
                }
            }
            if status == "canceled" { return nil }
            if status == "done" {
                rolledProgress[rowID] = 100
                return 100
            }
            let rawProg = Double(nonEmpty(row.rawCells[FocalMTableColumns.progress] ?? nil) ?? "0") ?? 0
            let clamped = max(0, min(100, rawProg))
            rolledProgress[rowID] = clamped
            return clamped
        }
        for row in rows { _ = computeProgress(for: row.id) }

        var summary = FocalWeightedProgressSummary()
        summary.totalCount = rows.count
        summary.collapsedCount = collapsedRowIDs.count
        for row in rows {
            let status = (nonEmpty(row.rawCells[FocalMTableColumns.status] ?? nil) ?? "todo").lowercased()
            switch status {
            case "done": summary.doneCount += 1
            case "doing": summary.inProgressCount += 1
            case "blocked": summary.blockedCount += 1
            default: break
            }
        }
        var rootWeightedSum = 0.0
        var rootWeightTotal = 0.0
        for rootID in roots {
            guard let p = computeProgress(for: rootID) else { continue }
            let w = positiveWeight(rowByID[rootID]?.rawCells[FocalMTableColumns.weight] ?? nil)
            rootWeightedSum += p * w
            rootWeightTotal += w
        }
        summary.totalWeight = rootWeightTotal
        summary.weightedProgress = rootWeightTotal > 0 ? (rootWeightedSum / rootWeightTotal) : 0

        var visibleIDs: [RowID] = []
        var visitedDFS: Set<RowID> = []
        func appendSubtree(_ rowID: RowID) {
            guard visitedDFS.insert(rowID).inserted else { return }
            visibleIDs.append(rowID)
            guard !collapsedRowIDs.contains(rowID) else { return }
            for childID in childrenByParent[rowID] ?? [] {
                appendSubtree(childID)
            }
        }
        for rootID in roots { appendSubtree(rootID) }
        for row in rows where !visitedDFS.contains(row.id) { appendSubtree(row.id) }

        let hasLegacyUID = rows.contains { row in
            guard let uid = nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) else { return false }
            return isLegacyCrockfordID(uid) && EntityAndPathFieldCodec.parseUniqueIDComponents(uid) == nil
        }
        let columns = mode.visibleColumns.map { col -> ColumnDefinition in
            if hasLegacyUID && col.id == FocalMTableColumns.uid {
                return ColumnDefinition(id: col.id, name: col.name, typeID: .text, isReadOnly: true)
            }
            return col
        }
        let schema = TableSchema(columns: columns)
        let visibleColumnSet = Set(columns.map(\.id))
        var rolledRowIDs: Set<RowID> = []
        let projectedRows: [(id: RowID, rawCells: [ColumnID: String?])] = visibleIDs.compactMap { rowID in
            guard let row = rowByID[rowID] else { return nil }
            var cells: [ColumnID: String?] = [:]
            for (colID, val) in row.rawCells where visibleColumnSet.contains(colID) {
                cells[colID] = val
            }
            if visibleColumnSet.contains(FocalMTableColumns.parentID),
               let parentID = parentByRow[rowID],
               let parentRow = rowByID[parentID] {
                let rawParent = nonEmpty(row.rawCells[FocalMTableColumns.parentID] ?? nil) ?? parentID.rawValue
                let parentUID = nonEmpty(parentRow.rawCells[FocalMTableColumns.uid] ?? nil) ?? rawParent
                if let parentTitle = nonEmpty(parentRow.rawCells[FocalMTableColumns.title] ?? nil) {
                    cells[FocalMTableColumns.parentID] = "\(parentTitle) (\(parentUID))"
                }
            }
            if !(childrenByParent[rowID] ?? []).isEmpty,
               visibleColumnSet.contains(FocalMTableColumns.progress),
               let rolled = rolledProgress[rowID] {
                cells[FocalMTableColumns.progress] = String(Int(rolled.rounded()))
                rolledRowIDs.insert(rowID)
            }
            return (id: rowID, rawCells: cells)
        }

        let base = BaseArenaSnapshot(
            datasetID: FocalMTableIdentifiers.tasksDatasetID,
            generation: revision,
            schema: schema,
            rows: projectedRows
        )
        let token = SnapshotToken(
            datasetID: FocalMTableIdentifiers.tasksDatasetID,
            revision: revision,
            baseGeneration: revision,
            deltaVersion: 0
        )
        let snapshot = DatasetSnapshot(base: base, schema: schema, token: token)

        let hierarchyStore = RowHierarchyStore(
            binding: .internalStore,
            parentByRow: parentByRow,
            childOrderByParent: childrenByParent,
            rootOrder: roots
        )
        let titleColIdx = columns.firstIndex(where: { $0.id == FocalMTableColumns.title }) ?? 0
        let builtCtx = HierarchyTreeRenderContext.build(
            visibleRowIDs: visibleIDs,
            hierarchy: hierarchyStore,
            viewMode: .tree,
            collapsedRowIDs: collapsedRowIDs,
            columns: columns,
            headerRowOffset: 0,
            rolledUpRowIDsByColumn: rolledRowIDs.isEmpty ? [:] : [FocalMTableColumns.progress: rolledRowIDs]
        )
        let ctx = HierarchyTreeRenderContext(
            isTreeMode: true,
            treeColumnIndex: titleColIdx,
            rowsByIndex: builtCtx.rowsByIndex,
            collapsedRowIDs: collapsedRowIDs,
            hiddenColumnIDs: builtCtx.hiddenColumnIDs,
            rolledUpRowIDsByColumn: builtCtx.rolledUpRowIDsByColumn,
            rollupCycleColumnIDs: builtCtx.rollupCycleColumnIDs
        )
        return Output(
            snapshot: snapshot,
            hierarchyContext: ctx,
            summary: summary,
            childIDsByParent: childrenByParent,
            usesTextFallbackForUID: hasLegacyUID
        )
    }

    private static func positiveWeight(_ raw: String?) -> Double {
        guard let trimmed = nonEmpty(raw), let val = Double(trimmed), val.isFinite, val > 0 else { return 1.0 }
        return val
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
#endif
