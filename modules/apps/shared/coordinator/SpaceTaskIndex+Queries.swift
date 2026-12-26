import FocalCore
import Foundation

extension SpaceTaskIndex {
    public func queryGrid(
        filter: TaskFilter,
        groupBy: TaskGroupKey,
        sortBy: TaskSortKey
    ) async throws -> TaskGridSnapshot {
        let activeParentIDs = activeTaskParentIDs()
        let tokens = Self.searchTokens(from: filter.searchQuery)
        let hasNonEmptyQuery = !(filter.searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasNonEmptyQuery && tokens.isEmpty {
            return TaskGridSnapshot(tasks: [], groups: [], totalRollup: Self.emptyRollup)
        }
        let matched = tasksByAnchor.values.filter { Self.matches(row: $0, filter: filter, tokens: tokens) }
        let sortedNodes = matched.map(\.node).sorted { Self.compareTasks($0, $1, sortBy: sortBy) }
        let (groups, total) = Self.buildRollups(rows: matched, groupBy: groupBy, parentIDs: activeParentIDs)
        return TaskGridSnapshot(tasks: sortedNodes, groups: groups, totalRollup: total)
    }

    public func searchFTS(query: String, limit: Int = 50) async throws -> [TaskNode] {
        guard limit > 0 else { return [] }
        let tokens = Self.searchTokens(from: query)
        guard !tokens.isEmpty else { return [] }
        let matches = tasksByAnchor.values
            .filter { $0.recordKind == .task && Self.matchesTokens(row: $0, tokens: tokens) }
            .map(\.node)
            .sorted { Self.compareTasks($0, $1, sortBy: .lineOrder) }
        return Array(matches.prefix(limit))
    }

    public func fetchClipRecords(
        mountID: String? = nil,
        projectID: String? = nil,
        includePrivate: Bool = true,
        searchQuery: String? = nil,
        limit: Int = 200
    ) async throws -> [TaskFileDocument] {
        guard limit > 0 else { return [] }
        let tokens = Self.searchTokens(from: searchQuery)
        let hasQuery = !(searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasQuery && tokens.isEmpty { return [] }
        let docs = tasksByAnchor.values.compactMap { row -> TaskFileDocument? in
            guard row.recordKind == .clip, let doc = row.sourceDocument else { return nil }
            if !includePrivate && row.node.meta.isPrivate { return nil }
            if let mountID, !mountID.isEmpty, row.mountID != mountID { return nil }
            if let projectID, !projectID.isEmpty, row.projectID != projectID { return nil }
            if !tokens.isEmpty && !Self.matchesTokens(row: row, tokens: tokens) { return nil }
            return doc
        }
        return Array(docs.sorted {
            if $0.projectPath != $1.projectPath { return $0.projectPath < $1.projectPath }
            return $0.filePath < $1.filePath
        }.prefix(limit))
    }

    public func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) async throws -> WorkspaceAnalyticsReport {
        let refDate = Self.resolveReferenceDate(referenceDate)
        let activeParentIDs = activeTaskParentIDs()
        let taskRows = tasksByAnchor.values.filter {
            $0.recordKind == .task && (includePrivate || !$0.node.meta.isPrivate)
        }
        let (statusGroups, total) = Self.buildRollups(rows: taskRows, groupBy: .status, parentIDs: activeParentIDs)
        var statusCounts = Dictionary(uniqueKeysWithValues: TaskStatus.allCases.map { ($0, 0) })
        for group in statusGroups {
            if let status = TaskStatus(rawValue: group.groupLabel) {
                statusCounts[status] = group.totalCount
            }
        }
        let (priorityGroups, _) = Self.buildRollups(rows: taskRows, groupBy: .priority, parentIDs: activeParentIDs)
        let priorityCounts = Self.buildPriorityBuckets(from: priorityGroups)
        var overdueCount = 0, dueTodayCount = 0
        var doneTodayTasks: [AnalyticsTaskSummary] = []
        var canceledTodayTasks: [AnalyticsTaskSummary] = []
        var doingTasks: [AnalyticsTaskSummary] = []
        var blockedTasks: [AnalyticsTaskSummary] = []
        var dueOrOverdueTasks: [AnalyticsTaskSummary] = []
        var trendBuckets: [String: (count: Int, act: Int)] = [:]
        let dates = Self.trailingDates(endingAt: refDate, count: 30)
        let startDate = dates.first ?? refDate
        let orderedRows = taskRows.sorted { Self.compareTasks($0.node, $1.node, sortBy: .lineOrder) }
        for row in orderedRows {
            let n = row.node
            let isLeaf = !activeParentIDs.contains(n.anchorID)
            let act = n.meta.actualMinutes ?? 0
            let summary = AnalyticsTaskSummary(
                anchorID: n.anchorID, title: n.title, priority: n.meta.priority,
                isPrivate: n.meta.isPrivate, isLeaf: isLeaf, actualMinutes: act,
                estimatedMinutes: n.meta.estimatedMinutes ?? 0, due: n.meta.due,
                projectPath: n.projectPath, lineNumber: n.lineNumber
            )
            if n.status == .doing { doingTasks.append(summary) }
            if n.status == .blocked { blockedTasks.append(summary) }
            if let done = n.meta.done, done.count >= 10 {
                let day = String(done.prefix(10))
                if n.status == .done {
                    if day == refDate { doneTodayTasks.append(summary) }
                    if day >= startDate && day <= refDate {
                        var cur = trendBuckets[day] ?? (0, 0)
                        cur.count += 1
                        cur.act += isLeaf ? act : 0
                        trendBuckets[day] = cur
                    }
                } else if n.status == .canceled && day == refDate {
                    canceledTodayTasks.append(summary)
                }
            }
            if (n.status == .todo || n.status == .doing || n.status == .blocked),
               let due = n.meta.due, due.count >= 10 {
                let dueDay = String(due.prefix(10))
                if dueDay < refDate {
                    overdueCount += 1
                    dueOrOverdueTasks.append(summary)
                } else if dueDay == refDate {
                    dueTodayCount += 1
                    dueOrOverdueTasks.append(summary)
                }
            }
        }
        let trend30Days = dates.map { day in
            let hit = trendBuckets[day]
            return DailyCompletionPoint(date: day, completedCount: hit?.count ?? 0, actualLeafMinutes: hit?.act ?? 0)
        }
        let doneTodayLeafActual = doneTodayTasks.reduce(0) { $0 + ($1.isLeaf ? $1.actualMinutes : 0) }
        return WorkspaceAnalyticsReport(
            referenceDate: refDate, includePrivate: includePrivate,
            scannedFileCount: taskProjectPaths.count, totalCount: total.totalCount,
            leafCount: total.leafCount, doneLeafCount: total.doneLeafCount,
            statusCounts: statusCounts, priorityCounts: priorityCounts,
            overdueCount: overdueCount, dueTodayCount: dueTodayCount,
            estimatedLeafMinutes: total.estimatedMinutesSum, actualLeafMinutes: total.actualMinutesSum,
            doneTodayCount: doneTodayTasks.count, canceledTodayCount: canceledTodayTasks.count,
            doneTodayLeafActualMinutes: doneTodayLeafActual,
            trend7Days: Array(trend30Days.suffix(7)), trend30Days: trend30Days,
            doneTodayTasks: doneTodayTasks, doingTasks: doingTasks,
            blockedTasks: blockedTasks, dueOrOverdueTasks: dueOrOverdueTasks,
            canceledTodayTasks: canceledTodayTasks
        )
    }

    private func activeTaskParentIDs() -> Set<AnchorID> {
        var ids = Set<AnchorID>()
        for row in tasksByAnchor.values where row.recordKind == .task && !row.isArchived {
            if let parentID = row.node.parentAnchorID { ids.insert(parentID) }
        }
        return ids
    }
}
