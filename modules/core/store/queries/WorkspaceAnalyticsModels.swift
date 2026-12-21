import Foundation

/// Single priority bucket aggregated with leaf-only progress counts.
public struct PriorityDistributionBucket: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let priority: Priority?
    public let label: String
    public let totalCount: Int
    public let leafCount: Int
    public let doneLeafCount: Int

    public init(
        priority: Priority?,
        label: String,
        totalCount: Int,
        leafCount: Int,
        doneLeafCount: Int
    ) {
        self.id = label
        self.priority = priority
        self.label = label
        self.totalCount = totalCount
        self.leafCount = leafCount
        self.doneLeafCount = doneLeafCount
    }
}

/// Daily completion trend bucket keyed by `YYYY-MM-DD` (derived from `done:` date prefix).
public struct DailyCompletionPoint: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let date: String
    public let completedCount: Int
    public let actualLeafMinutes: Int

    public var id: String { date }

    public init(date: String, completedCount: Int, actualLeafMinutes: Int) {
        self.date = date
        self.completedCount = completedCount
        self.actualLeafMinutes = actualLeafMinutes
    }
}

/// Compact task projection used by daily/weekly Markdown report generation.
public struct AnalyticsTaskSummary: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let anchorID: AnchorID
    public let title: String
    public let priority: Priority?
    public let isPrivate: Bool
    public let isLeaf: Bool
    public let actualMinutes: Int
    public let estimatedMinutes: Int
    public let due: String?
    public let projectPath: String
    public let lineNumber: Int

    public var id: AnchorID { anchorID }

    public init(
        anchorID: AnchorID,
        title: String,
        priority: Priority?,
        isPrivate: Bool,
        isLeaf: Bool,
        actualMinutes: Int,
        estimatedMinutes: Int,
        due: String?,
        projectPath: String,
        lineNumber: Int
    ) {
        self.anchorID = anchorID
        self.title = title
        self.priority = priority
        self.isPrivate = isPrivate
        self.isLeaf = isLeaf
        self.actualMinutes = actualMinutes
        self.estimatedMinutes = estimatedMinutes
        self.due = due
        self.projectPath = projectPath
        self.lineNumber = lineNumber
    }
}

/// Immutable workspace-wide analytics snapshot respecting `includePrivate` and leaf-only effort rollup.
public struct WorkspaceAnalyticsReport: Sendable, Equatable, Codable {
    public let referenceDate: String
    public let includePrivate: Bool
    public let scannedFileCount: Int
    public let totalCount: Int
    public let leafCount: Int
    public let doneLeafCount: Int
    public let statusCounts: [TaskStatus: Int]
    public let priorityCounts: [PriorityDistributionBucket]
    public let overdueCount: Int
    public let dueTodayCount: Int
    public let estimatedLeafMinutes: Int
    public let actualLeafMinutes: Int
    public let doneTodayCount: Int
    public let canceledTodayCount: Int
    public let doneTodayLeafActualMinutes: Int
    public let trend7Days: [DailyCompletionPoint]
    public let trend30Days: [DailyCompletionPoint]
    public let doneTodayTasks: [AnalyticsTaskSummary]
    public let doingTasks: [AnalyticsTaskSummary]
    public let blockedTasks: [AnalyticsTaskSummary]
    public let dueOrOverdueTasks: [AnalyticsTaskSummary]
    public let canceledTodayTasks: [AnalyticsTaskSummary]

    public var completionRate: Double {
        leafCount > 0 ? Double(doneLeafCount) / Double(leafCount) : 0
    }

    public var dueOrOverdueCount: Int {
        overdueCount + dueTodayCount
    }

    public var rollupSummary: TaskGroupRollup {
        TaskGroupRollup(
            groupLabel: "all",
            totalCount: totalCount,
            leafCount: leafCount,
            doneLeafCount: doneLeafCount,
            estimatedMinutesSum: estimatedLeafMinutes,
            actualMinutesSum: actualLeafMinutes
        )
    }

    public func count(for status: TaskStatus) -> Int {
        statusCounts[status] ?? 0
    }

    public func markdownDailyReport() -> String {
        WorkspaceAnalyticsFormatter.renderDailyMarkdown(for: self)
    }

    public func markdownWeeklyReport() -> String {
        WorkspaceAnalyticsFormatter.renderWeeklyMarkdown(for: self)
    }

    public init(
        referenceDate: String,
        includePrivate: Bool,
        scannedFileCount: Int,
        totalCount: Int,
        leafCount: Int,
        doneLeafCount: Int,
        statusCounts: [TaskStatus: Int],
        priorityCounts: [PriorityDistributionBucket],
        overdueCount: Int,
        dueTodayCount: Int,
        estimatedLeafMinutes: Int,
        actualLeafMinutes: Int,
        doneTodayCount: Int,
        canceledTodayCount: Int,
        doneTodayLeafActualMinutes: Int,
        trend7Days: [DailyCompletionPoint],
        trend30Days: [DailyCompletionPoint],
        doneTodayTasks: [AnalyticsTaskSummary],
        doingTasks: [AnalyticsTaskSummary],
        blockedTasks: [AnalyticsTaskSummary],
        dueOrOverdueTasks: [AnalyticsTaskSummary],
        canceledTodayTasks: [AnalyticsTaskSummary]
    ) {
        self.referenceDate = referenceDate
        self.includePrivate = includePrivate
        self.scannedFileCount = scannedFileCount
        self.totalCount = totalCount
        self.leafCount = leafCount
        self.doneLeafCount = doneLeafCount
        self.statusCounts = statusCounts
        self.priorityCounts = priorityCounts
        self.overdueCount = overdueCount
        self.dueTodayCount = dueTodayCount
        self.estimatedLeafMinutes = estimatedLeafMinutes
        self.actualLeafMinutes = actualLeafMinutes
        self.doneTodayCount = doneTodayCount
        self.canceledTodayCount = canceledTodayCount
        self.doneTodayLeafActualMinutes = doneTodayLeafActualMinutes
        self.trend7Days = trend7Days
        self.trend30Days = trend30Days
        self.doneTodayTasks = doneTodayTasks
        self.doingTasks = doingTasks
        self.blockedTasks = blockedTasks
        self.dueOrOverdueTasks = dueOrOverdueTasks
        self.canceledTodayTasks = canceledTodayTasks
    }
}
