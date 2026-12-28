#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench

/// Workbench-aware projection extension layering search, filter rules, multi-column sorting,
/// and grouping atop `FocalMacMTableProjectionBuilder`'s `parent_id` tree folding and rollups.
extension FocalMacMTableProjectionBuilder {
    static func build(
        rows: [(id: RowID, rawCells: [ColumnID: String?])],
        mode: FocalMacComplexityMode,
        collapsedRowIDs: Set<RowID>,
        revision: UInt64,
        workbenchState: TableWorkbenchState?,
        visibleColumnIDsOverride: [ColumnID]? = nil,
        sidebarContext: FocalSidebarFilterContext? = nil
    ) -> Output {
        guard let state = workbenchState, requiresWorkbenchProjection(state: state, visibleColumnIDsOverride: visibleColumnIDsOverride, mode: mode, sidebarContext: sidebarContext) else {
            return build(rows: rows, mode: mode, collapsedRowIDs: collapsedRowIDs, revision: revision)
        }

        // Start from the canonical tree + rollup projection so `parent_id` formatting,
        // weighted progress rollups, and legacy UID fallback stay single-sourced.
        let baseOut = build(rows: rows, mode: mode, collapsedRowIDs: [], revision: revision)
        let fullSchema = FocalMTableSchemaBootstrap.tasksSchema
        let hasLegacyUID = baseOut.usesTextFallbackForUID
        let fullColumns = fullSchema.columns.map { col -> ColumnDefinition in
            if hasLegacyUID && col.id == FocalMTableColumns.uid {
                return ColumnDefinition(id: col.id, name: col.name, typeID: .text, isReadOnly: true)
            }
            return col
        }
        let rowByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let baseRawByID = buildParentAndIDMaps(rows: rows)

        let query = state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSidebarFilter = (sidebarContext?.isActive == true)
        let directMatchIDs: Set<RowID> = Set(rows.compactMap { row in
            if let ctx = sidebarContext, ctx.isActive, !FocalSidebarFilterMatcher.matches(rawCells: row.rawCells, context: ctx, fullColumns: fullColumns) {
                return nil
            }
            if !query.isEmpty {
                let hit = fullColumns.contains { col in
                    ((row.rawCells[col.id] ?? nil) ?? "").localizedCaseInsensitiveContains(query)
                }
                if !hit { return nil }
            }
            for rule in state.filterRules {
                let text = (row.rawCells[rule.columnID] ?? nil) ?? ""
                if !rule.matches(text) { return nil }
            }
            return row.id
        })

        // Include ancestors of matched rows when displaying tree mode so hierarchy stays connected.
        let effectiveGroupByID = state.groupByColumnID ?? sidebarContext?.effectiveGroupByColumnID
        let isGrouped = (effectiveGroupByID != nil)
        var includedIDs = directMatchIDs
        if !isGrouped && (!query.isEmpty || !state.filterRules.isEmpty || hasSidebarFilter) {
            for rowID in directMatchIDs {
                var cur = baseRawByID.parentByRow[rowID]
                var guardSet = Set<RowID>()
                while let p = cur, guardSet.insert(p).inserted {
                    includedIDs.insert(p)
                    cur = baseRawByID.parentByRow[p]
                }
            }
        }

        // Build a lookup snapshot covering all columns so sorting/grouping work even on hidden columns.
        let evalBase = BaseArenaSnapshot(
            datasetID: FocalMTableIdentifiers.tasksDatasetID,
            generation: revision,
            schema: TableSchema(columns: fullColumns),
            rows: rows
        )
        let evalSnapshot = DatasetSnapshot(base: evalBase, schema: TableSchema(columns: fullColumns))
        let activeSorts = state.effectiveMultiSorts.isEmpty ? (sidebarContext?.effectiveSortKeys ?? []) : state.effectiveMultiSorts
        let sortSummary = formatSortSummary(activeSorts, columns: fullColumns)

        let targetColumns = resolveVisibleColumns(
            mode: mode,
            fullColumns: fullColumns,
            overrideIDs: visibleColumnIDsOverride,
            hiddenIDs: state.hiddenColumnIDs,
            columnOrder: state.columnOrder
        )
        let visibleSet = Set(targetColumns.map(\.id))

        let displayIDs: [RowID]
        let groupHeaders: [Int: GridGroupHeaderInfo]
        let groupCounts: [(label: String, count: Int)]
        let hierarchyCtx: HierarchyTreeRenderContext

        if let groupColID = effectiveGroupByID, let groupCol = fullColumns.first(where: { $0.id == groupColID }) {
            var matchedOrder = rows.map(\.id).filter { directMatchIDs.contains($0) }
            if !activeSorts.isEmpty {
                matchedOrder = WorkspaceViewSpaceProjector.sortRows(matchedOrder, by: activeSorts, in: evalSnapshot)
            }
            let grouped = WorkspaceViewSpaceProjector.buildGroupedOrder(
                matched: matchedOrder,
                rawSnapshot: evalSnapshot,
                groupCol: groupCol,
                headerOffset: 0,
                collapsedKeys: state.collapsedGroupKeys
            )
            displayIDs = grouped.order
            groupHeaders = grouped.headers
            groupCounts = grouped.counts
            hierarchyCtx = HierarchyTreeRenderContext(isTreeMode: false, treeColumnIndex: 0, rowsByIndex: [:], collapsedRowIDs: [])
        } else {
            groupHeaders = [:]
            groupCounts = []
            let filteredRoots = baseRawByID.roots.filter { includedIDs.contains($0) }
            let sortedRoots = activeSorts.isEmpty
                ? filteredRoots
                : WorkspaceViewSpaceProjector.sortRows(filteredRoots, by: activeSorts, in: evalSnapshot)
            var filteredChildren: [RowID: [RowID]] = [:]
            for (parentID, kids) in baseRawByID.childrenByParent where includedIDs.contains(parentID) {
                let kept = kids.filter { includedIDs.contains($0) }
                if !kept.isEmpty {
                    filteredChildren[parentID] = activeSorts.isEmpty
                        ? kept
                        : WorkspaceViewSpaceProjector.sortRows(kept, by: activeSorts, in: evalSnapshot)
                }
            }
            var dfsIDs: [RowID] = []
            var visited = Set<RowID>()
            func appendSubtree(_ rowID: RowID) {
                guard visited.insert(rowID).inserted else { return }
                dfsIDs.append(rowID)
                guard !collapsedRowIDs.contains(rowID) else { return }
                for childID in filteredChildren[rowID] ?? [] { appendSubtree(childID) }
            }
            for rootID in sortedRoots { appendSubtree(rootID) }
            for row in rows where includedIDs.contains(row.id) && !visited.contains(row.id) { appendSubtree(row.id) }
            displayIDs = dfsIDs
            let hierarchyStore = RowHierarchyStore(
                parentByRow: baseRawByID.parentByRow.filter { includedIDs.contains($0.key) && includedIDs.contains($0.value) },
                childOrderByParent: filteredChildren,
                rootOrder: sortedRoots
            )
            let titleColIdx = targetColumns.firstIndex(where: { $0.id == FocalMTableColumns.title }) ?? 0
            let builtCtx = HierarchyTreeRenderContext.build(
                visibleRowIDs: displayIDs,
                hierarchy: hierarchyStore,
                viewMode: .tree,
                collapsedRowIDs: collapsedRowIDs,
                columns: targetColumns,
                headerRowOffset: 0,
                rolledUpRowIDsByColumn: baseOut.hierarchyContext.rolledUpRowIDsByColumn
            )
            hierarchyCtx = HierarchyTreeRenderContext(
                isTreeMode: true,
                treeColumnIndex: titleColIdx,
                rowsByIndex: builtCtx.rowsByIndex,
                collapsedRowIDs: collapsedRowIDs,
                hiddenColumnIDs: builtCtx.hiddenColumnIDs,
                rolledUpRowIDsByColumn: builtCtx.rolledUpRowIDsByColumn,
                rollupCycleColumnIDs: builtCtx.rollupCycleColumnIDs
            )
        }

        let projectedRows: [(id: RowID, rawCells: [ColumnID: String?])] = displayIDs.map { rowID in
            guard let row = rowByID[rowID] else { return (id: rowID, rawCells: [:]) }
            var cells: [ColumnID: String?] = [:]
            for (colID, val) in row.rawCells where visibleSet.contains(colID) { cells[colID] = val }
            if visibleSet.contains(FocalMTableColumns.parentID), let friendly = baseOut.snapshot.cell(rowID: rowID, columnID: FocalMTableColumns.parentID)?.raw {
                cells[FocalMTableColumns.parentID] = friendly
            }
            if !(baseOut.childIDsByParent[rowID] ?? []).isEmpty,
               visibleSet.contains(FocalMTableColumns.progress),
               let rolled = baseOut.snapshot.cell(rowID: rowID, columnID: FocalMTableColumns.progress)?.raw {
                cells[FocalMTableColumns.progress] = rolled
            }
            return (id: rowID, rawCells: cells)
        }
        let schema = TableSchema(columns: targetColumns)
        let base = BaseArenaSnapshot(datasetID: FocalMTableIdentifiers.tasksDatasetID, generation: revision, schema: schema, rows: projectedRows)
        let snapshot = DatasetSnapshot(base: base, schema: schema)
        var summary = baseOut.summary
        summary.collapsedCount = collapsedRowIDs.count
        return Output(
            snapshot: snapshot,
            hierarchyContext: hierarchyCtx,
            summary: summary,
            childIDsByParent: baseOut.childIDsByParent,
            usesTextFallbackForUID: hasLegacyUID,
            groupHeadersByRowIndex: groupHeaders,
            groupCounts: groupCounts,
            matchedRowCount: directMatchIDs.count,
            sortSummary: sortSummary
        )
    }

    private static func requiresWorkbenchProjection(
        state: TableWorkbenchState,
        visibleColumnIDsOverride: [ColumnID]?,
        mode: FocalMacComplexityMode,
        sidebarContext: FocalSidebarFilterContext?
    ) -> Bool {
        if sidebarContext?.isActive == true { return true }
        if !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if !state.filterRules.isEmpty { return true }
        if !state.effectiveMultiSorts.isEmpty { return true }
        if state.groupByColumnID != nil { return true }
        if !state.hiddenColumnIDs.isEmpty { return true }
        if !state.columnOrder.isEmpty { return true }
        if let override = visibleColumnIDsOverride, override != mode.visibleColumnIDs { return true }
        return false
    }

    private static func resolveVisibleColumns(
        mode: FocalMacComplexityMode,
        fullColumns: [ColumnDefinition],
        overrideIDs: [ColumnID]?,
        hiddenIDs: Set<ColumnID>,
        columnOrder: [ColumnID]
    ) -> [ColumnDefinition] {
        let lookup = Dictionary(uniqueKeysWithValues: fullColumns.map { ($0.id, $0) })
        let baseIDs = overrideIDs ?? mode.visibleColumnIDs
        let baseCols = baseIDs.compactMap { lookup[$0] }
        let orderedCols = columnOrder.isEmpty
            ? baseCols
            : WorkspaceColumnOrderSupport.orderedColumns(in: baseCols, order: columnOrder)
        let cols = orderedCols.filter { !hiddenIDs.contains($0.id) }
        return cols.isEmpty ? mode.visibleColumns : cols
    }

    private static func buildParentAndIDMaps(
        rows: [(id: RowID, rawCells: [ColumnID: String?])]
    ) -> (parentByRow: [RowID: RowID], childrenByParent: [RowID: [RowID]], roots: [RowID]) {
        var idByUID: [String: RowID] = [:]
        for row in rows {
            idByUID[row.id.rawValue] = row.id
            if let uid = (row.rawCells[FocalMTableColumns.uid] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty {
                idByUID[uid] = row.id
            }
        }
        var parentByRow: [RowID: RowID] = [:]
        var childrenByParent: [RowID: [RowID]] = [:]
        var roots: [RowID] = []
        for row in rows {
            let rawParent = (row.rawCells[FocalMTableColumns.parentID] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rawParent.isEmpty, let parentID = idByUID[rawParent], parentID != row.id {
                parentByRow[row.id] = parentID
                childrenByParent[parentID, default: []].append(row.id)
            } else {
                roots.append(row.id)
            }
        }
        return (parentByRow, childrenByParent, roots)
    }

    private static func formatSortSummary(_ sorts: [SortKey], columns: [ColumnDefinition]) -> String {
        guard !sorts.isEmpty else { return "未排序" }
        let nameByID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0.name) })
        return sorts.map { key in
            let name = nameByID[key.columnID] ?? key.columnID.rawValue
            return "\(name)\(key.direction == .ascending ? "↑" : "↓")"
        }.joined(separator: " · ")
    }
}
#endif
