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

    var isActive: Bool {
        if viewSpec != nil { return true }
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
        fullColumns: [ColumnDefinition]
    ) -> Bool {
        let filter = context.viewSpec?.filter
        let allowPrivate = context.includePrivate && (filter?.includePrivate ?? true)
        if !allowPrivate && isPrivateRow(rawCells) { return false }

        if let statuses = filter?.statuses, !statuses.isEmpty {
            let rawStatus = cell(rawCells, FocalMTableColumns.status).lowercased()
            let allowed = Set(statuses.map(\.rawValue))
            if !allowed.contains(rawStatus) { return false }
        }
        if let priorities = filter?.priorities, !priorities.isEmpty {
            let rawPriority = cell(rawCells, FocalMTableColumns.priority).lowercased()
            let allowed = Set(priorities.map(\.rawValue))
            if !allowed.contains(rawPriority) { return false }
        }
        if let tags = filter?.tags, !tags.isEmpty {
            let rowTags = parseTags(cell(rawCells, FocalMTableColumns.tags))
            let required = tags.map { $0.lowercased() }
            if !required.allSatisfy({ rowTags.contains($0) }) { return false }
        }
        if let prefix = filter?.projectPathPrefix?.trimmingCharacters(in: .whitespacesAndNewlines), !prefix.isEmpty {
            if !matchesProjectPrefix(rawCells: rawCells, prefix: prefix) { return false }
        }
        if let selectedProject = context.projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !selectedProject.isEmpty {
            if !matchesProjectPrefix(rawCells: rawCells, prefix: selectedProject) { return false }
        }
        let specQuery = filter?.searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !specQuery.isEmpty && !matchesQuery(rawCells: rawCells, query: specQuery, columns: fullColumns) {
            return false
        }
        let activeQuery = context.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !activeQuery.isEmpty && !matchesQuery(rawCells: rawCells, query: activeQuery, columns: fullColumns) {
            return false
        }
        return true
    }

    static func matches(task: TaskNode, context: FocalSidebarFilterContext) -> Bool {
        let filter = context.viewSpec?.filter
        let allowPrivate = context.includePrivate && (filter?.includePrivate ?? true)
        if !allowPrivate && task.meta.isPrivate { return false }
        if let statuses = filter?.statuses, !statuses.isEmpty, !statuses.contains(task.status) { return false }
        if let priorities = filter?.priorities, !priorities.isEmpty {
            guard let p = task.meta.priority, priorities.contains(p) else { return false }
        }
        if let tags = filter?.tags, !tags.isEmpty {
            let taskTags = Set(task.meta.tags.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased() })
            if !tags.allSatisfy({ taskTags.contains($0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased()) }) { return false }
        }
        if let prefix = filter?.projectPathPrefix, !prefix.isEmpty {
            if !pathHasPrefix(task.projectPath, prefix: prefix) { return false }
        }
        if let selected = context.projectPath, !selected.isEmpty {
            if !pathHasPrefix(task.projectPath, prefix: selected) { return false }
        }
        let q = context.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty && !task.title.localizedCaseInsensitiveContains(q) && !task.projectPath.localizedCaseInsensitiveContains(q) {
            return false
        }
        return true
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
        includePrivate: Bool
    ) {
        let next = FocalSidebarFilterContext(
            viewSpec: viewSpec,
            projectPath: projectPath,
            searchQuery: searchQuery,
            includePrivate: includePrivate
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
        fallbackTasks: [TaskNode]
    ) -> Int {
        let ctx = FocalSidebarFilterContext(
            viewSpec: spec,
            projectPath: projectPath,
            searchQuery: searchQuery,
            includePrivate: includePrivate
        )
        if syncCoordinator != nil || !baseRows.isEmpty {
            let cols = FocalMTableSchemaBootstrap.tasksSchema.columns
            return baseRows.reduce(0) { acc, row in
                acc + (FocalSidebarFilterMatcher.matches(rawCells: row.rawCells, context: ctx, fullColumns: cols) ? 1 : 0)
            }
        }
        return fallbackTasks.reduce(0) { acc, task in
            acc + (FocalSidebarFilterMatcher.matches(task: task, context: ctx) ? 1 : 0)
        }
    }
}
#endif
