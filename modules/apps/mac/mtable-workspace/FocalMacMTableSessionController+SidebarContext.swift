#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Unidirectional sidebar context bridged from `AppCoordinator` into `FocalMacMTableSessionController`
/// so built-in `ViewSpec` presets, project tree selection, FTS query, and `#private` toggle drive MTable projection.
struct FocalSidebarFilterContext: Equatable, Sendable {
    var viewSpec: ViewSpec?
    var projectPath: String?
    var searchQuery: String = ""
    var includePrivate: Bool = true
    var analyticsDrilldownFilter: AnalyticsDrilldownFilter? = nil
    /// Precomputed parent identifiers (`col_uid` and `RowID.rawValue`) for `completedLeaves` matching.
    var nonLeafIdentifiers: Set<String> = []

    var isActive: Bool {
        if viewSpec != nil { return true }
        if analyticsDrilldownFilter != nil { return true }
        if let path = projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty { return true }
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return !includePrivate
    }

    var effectiveGroupByColumnID: ColumnID? {
        guard let spec = viewSpec else { return nil }
        switch spec.groupBy {
        case .none: return nil
        case .status: return FocalMTableColumns.status
        case .priority: return FocalMTableColumns.priority
        case .project: return FocalMTableColumns.projectRef
        case .section: return FocalMTableColumns.section
        case .custom(let name): return ColumnID(name)
        }
    }

    var effectiveSortKeys: [SortKey] {
        guard let spec = viewSpec else { return [] }
        switch spec.sortBy {
        case .lineOrder: return []
        case .priority: return [SortKey(columnID: FocalMTableColumns.priority, direction: .ascending)]
        case .due: return [SortKey(columnID: FocalMTableColumns.due, direction: .ascending)]
        case .status: return [SortKey(columnID: FocalMTableColumns.status, direction: .ascending)]
        case .title: return [SortKey(columnID: FocalMTableColumns.title, direction: .ascending)]
        }
    }
}

/// Pure matcher evaluating raw MTable row dictionaries against `FocalSidebarFilterContext`.
enum FocalSidebarFilterMatcher {
    static func matches(
        rawCells: [ColumnID: String?],
        context: FocalSidebarFilterContext,
        fullColumns: [ColumnDefinition],
        nonLeafIDs: Set<String>? = nil
    ) -> Bool {
        let filter = context.viewSpec?.filter
        let allowPrivate = context.includePrivate && (context.analyticsDrilldownFilter != nil || (filter?.includePrivate ?? true))
        if !allowPrivate && isPrivateRow(rawCells) { return false }

        if let drilldown = context.analyticsDrilldownFilter {
            let status = TaskStatus(rawValue: cell(rawCells, FocalMTableColumns.status).lowercased()) ?? .todo
            let rawPriority = cell(rawCells, FocalMTableColumns.priority).lowercased()
            let priority = rawPriority.isEmpty ? nil : Priority(rawValue: rawPriority)
            let due = cell(rawCells, FocalMTableColumns.due), done = cell(rawCells, FocalMTableColumns.doneAt)
            let estMin = parseMinutes(cell(rawCells, FocalMTableColumns.estMin)), actMin = parseMinutes(cell(rawCells, FocalMTableColumns.actMin))
            let uid = cell(rawCells, FocalMTableColumns.uid)
            let isLeaf = uid.isEmpty || !(nonLeafIDs ?? context.nonLeafIdentifiers).contains(uid)
            if !drilldown.matches(status: status, priority: priority, due: due.isEmpty ? nil : due, done: done.isEmpty ? nil : done, estimatedMinutes: estMin > 0 ? estMin : nil, actualMinutes: actMin > 0 ? actMin : nil, isLeaf: isLeaf) { return false }
        } else if let filter {
            if let statuses = filter.statuses, !statuses.isEmpty, !Set(statuses.map(\.rawValue)).contains(cell(rawCells, FocalMTableColumns.status).lowercased()) { return false }
            if let priorities = filter.priorities, !priorities.isEmpty, !Set(priorities.map(\.rawValue)).contains(cell(rawCells, FocalMTableColumns.priority).lowercased()) { return false }
            if let tags = filter.tags, !tags.isEmpty {
                let rowTags = parseTags(cell(rawCells, FocalMTableColumns.tags))
                if !tags.map({ $0.lowercased() }).allSatisfy({ rowTags.contains($0) }) { return false }
            }
            if let prefix = filter.projectPathPrefix?.trimmingCharacters(in: .whitespacesAndNewlines), !prefix.isEmpty, !matchesProjectPrefix(rawCells: rawCells, prefix: prefix) { return false }
            let specQuery = filter.searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !specQuery.isEmpty && !matchesQuery(rawCells: rawCells, query: specQuery, columns: fullColumns) { return false }
        }
        if let selectedProject = context.projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !selectedProject.isEmpty, !matchesProjectPrefix(rawCells: rawCells, prefix: selectedProject) { return false }
        let activeQuery = context.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return activeQuery.isEmpty || matchesQuery(rawCells: rawCells, query: activeQuery, columns: fullColumns)
    }

    static func matches(task: TaskNode, context: FocalSidebarFilterContext, nonLeafAnchorIDs: Set<AnchorID>? = nil) -> Bool {
        let filter = context.viewSpec?.filter
        let allowPrivate = context.includePrivate && (context.analyticsDrilldownFilter != nil || (filter?.includePrivate ?? true))
        if !allowPrivate && task.meta.isPrivate { return false }

        if let drilldown = context.analyticsDrilldownFilter {
            let isLeaf = nonLeafAnchorIDs.map { !$0.contains(task.anchorID) } ?? !context.nonLeafIdentifiers.contains(task.anchorID.rawValue)
            if !drilldown.matches(task: task, isLeaf: isLeaf) { return false }
        } else if let filter {
            if let statuses = filter.statuses, !statuses.isEmpty, !statuses.contains(task.status) { return false }
            if let priorities = filter.priorities, !priorities.isEmpty {
                guard let p = task.meta.priority, priorities.contains(p) else { return false }
            }
            if let tags = filter.tags, !tags.isEmpty {
                let trimSet = CharacterSet(charactersIn: "# ")
                let taskTags = Set(task.meta.tags.map { $0.trimmingCharacters(in: trimSet).lowercased() })
                if !tags.allSatisfy({ taskTags.contains($0.trimmingCharacters(in: trimSet).lowercased()) }) { return false }
            }
            if let prefix = filter.projectPathPrefix, !prefix.isEmpty, !pathHasPrefix(task.projectPath, prefix: prefix) { return false }
        }
        if let selected = context.projectPath, !selected.isEmpty, !pathHasPrefix(task.projectPath, prefix: selected) { return false }
        let q = context.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || task.title.localizedCaseInsensitiveContains(q) || task.projectPath.localizedCaseInsensitiveContains(q)
    }

    static func nonLeafIdentifiers(in rows: [(id: RowID, rawCells: [ColumnID: String?])]) -> Set<String> {
        var rowByKey: [String: (id: RowID, uid: String)] = [:]
        for row in rows {
            let uid = cell(row.rawCells, FocalMTableColumns.uid)
            let entry = (id: row.id, uid: uid)
            rowByKey[row.id.rawValue] = entry
            if !uid.isEmpty { rowByKey[uid] = entry }
        }
        var result = Set<String>()
        for row in rows {
            let parent = cell(row.rawCells, FocalMTableColumns.parentID)
            guard !parent.isEmpty else { continue }
            result.insert(parent)
            if let target = rowByKey[parent], target.id != row.id {
                result.insert(target.id.rawValue)
                if !target.uid.isEmpty { result.insert(target.uid) }
            }
        }
        return result
    }

    static func nonLeafAnchorIDs(in tasks: [TaskNode]) -> Set<AnchorID> {
        Set(tasks.compactMap(\.parentAnchorID))
    }

    private static func parseMinutes(_ raw: String) -> Int {
        guard !raw.isEmpty else { return 0 }
        if let value = Int(raw) { return max(0, value) }
        if let value = Double(raw), value.isFinite { return max(0, Int(value.rounded())) }
        return 0
    }

    private static func cell(_ rawCells: [ColumnID: String?], _ id: ColumnID) -> String {
        ((rawCells[id] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isPrivateRow(_ rawCells: [ColumnID: String?]) -> Bool {
        let flag = cell(rawCells, FocalMTableColumns.isPrivate).lowercased()
        if flag == "true" || flag == "1" || flag == "yes" { return true }
        return parseTags(cell(rawCells, FocalMTableColumns.tags)).contains("private")
    }

    private static func parseTags(_ raw: String) -> Set<String> {
        Set(
            raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased() }
                .filter { !$0.isEmpty }
        )
    }

    private static func matchesProjectPrefix(rawCells: [ColumnID: String?], prefix: String) -> Bool {
        let sourceMD = cell(rawCells, FocalMTableColumns.sourceMD)
        if !sourceMD.isEmpty && pathHasPrefix(sourceMD, prefix: prefix) { return true }
        let projectRef = cell(rawCells, FocalMTableColumns.projectRef)
        if !projectRef.isEmpty && pathHasPrefix(projectRef, prefix: prefix) { return true }
        return false
    }

    private static func pathHasPrefix(_ path: String, prefix: String) -> Bool {
        let normPath = ProjectNodeCodec.normalizeProjectPath(path).lowercased()
        let normPrefix = ProjectNodeCodec.normalizeProjectPath(prefix).lowercased()
        guard !normPrefix.isEmpty else { return true }
        return normPath == normPrefix || normPath.hasPrefix(normPrefix + "/")
    }

    private static func matchesQuery(
        rawCells: [ColumnID: String?],
        query: String,
        columns: [ColumnDefinition]
    ) -> Bool {
        columns.contains { col in
            cell(rawCells, col.id).localizedCaseInsensitiveContains(query)
        }
    }
}

@MainActor
extension FocalMacMTableSessionController {
    /// Applies unidirectional sidebar context from `AppCoordinator` and refreshes the MTable projection when changed.
    func syncSidebarContext(
        viewSpec: ViewSpec?,
        projectPath: String?,
        searchQuery: String,
        includePrivate: Bool,
        analyticsDrilldownFilter: AnalyticsDrilldownFilter? = nil
    ) {
        let nonLeafIDs = (analyticsDrilldownFilter?.requiresLeafCheck == true) ? FocalSidebarFilterMatcher.nonLeafIdentifiers(in: baseRows) : []
        let next = FocalSidebarFilterContext(
            viewSpec: viewSpec, projectPath: projectPath, searchQuery: searchQuery,
            includePrivate: includePrivate, analyticsDrilldownFilter: analyticsDrilldownFilter,
            nonLeafIdentifiers: nonLeafIDs
        )
        guard sidebarFilterContext != next else { return }
        let viewSpecChanged = (sidebarFilterContext.viewSpec?.id != next.viewSpec?.id)
            || (sidebarFilterContext.viewSpec?.groupBy != next.viewSpec?.groupBy)
        sidebarFilterContext = next
        if viewSpecChanged {
            let tid = FocalMTableIdentifiers.primaryTableID
            let nextGroupBy = next.effectiveGroupByColumnID
            ensureWorkbenchLoaded(for: tid)
            workbenchController.updateWorkbenchState(for: tid) { state in
                state.groupByColumnID = nextGroupBy
                state.collapsedGroupKeys.removeAll()
            }
            notifyWorkbenchChanged(for: tid)
        } else {
            rebuildProjection()
        }
        pruneStaleSelection()
    }

    /// Computes live match count for a sidebar preset badge using active MTable rows (or snapshot tasks before attach).
    func matchingRowCount(
        for spec: ViewSpec,
        projectPath: String?,
        searchQuery: String,
        includePrivate: Bool,
        analyticsDrilldownFilter: AnalyticsDrilldownFilter? = nil,
        fallbackTasks: [TaskNode]
    ) -> Int {
        let ctx = FocalSidebarFilterContext(
            viewSpec: spec, projectPath: projectPath, searchQuery: searchQuery,
            includePrivate: includePrivate, analyticsDrilldownFilter: analyticsDrilldownFilter
        )
        let needLeaf = (analyticsDrilldownFilter?.requiresLeafCheck == true)
        if syncCoordinator != nil || !baseRows.isEmpty {
            let cols = FocalMTableSchemaBootstrap.tasksSchema.columns
            let nonLeafIDs = needLeaf ? FocalSidebarFilterMatcher.nonLeafIdentifiers(in: baseRows) : nil
            return baseRows.reduce(0) { $0 + (FocalSidebarFilterMatcher.matches(rawCells: $1.rawCells, context: ctx, fullColumns: cols, nonLeafIDs: nonLeafIDs) ? 1 : 0) }
        }
        let nonLeafAnchors = needLeaf ? FocalSidebarFilterMatcher.nonLeafAnchorIDs(in: fallbackTasks) : nil
        return fallbackTasks.reduce(0) { $0 + (FocalSidebarFilterMatcher.matches(task: $1, context: ctx, nonLeafAnchorIDs: nonLeafAnchors) ? 1 : 0) }
    }
}
#endif
