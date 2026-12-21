import Foundation

/// Filter criteria for querying the derived SQLite task index.
public struct TaskFilter: Sendable, Equatable, Hashable, Codable {
    public let statuses: Set<TaskStatus>?
    public let priorities: Set<Priority>?
    public let tags: Set<String>?
    public let projectPathPrefix: String?
    public let searchQuery: String?
    public let includePrivate: Bool

    public init(
        statuses: Set<TaskStatus>? = nil,
        priorities: Set<Priority>? = nil,
        tags: Set<String>? = nil,
        projectPathPrefix: String? = nil,
        searchQuery: String? = nil,
        includePrivate: Bool = true
    ) {
        self.statuses = statuses
        self.priorities = priorities
        self.tags = tags
        self.projectPathPrefix = projectPathPrefix
        self.searchQuery = searchQuery
        self.includePrivate = includePrivate
    }

    public static let all = TaskFilter()
}

/// Grouping dimension for SmartGrid views.
public enum TaskGroupKey: Sendable, Equatable, Hashable, Codable {
    case none
    case status
    case priority
    case project
    case section
    case customColumn(String)
}

/// Sorting dimension for SmartGrid views.
public enum TaskSortKey: String, Sendable, Equatable, Hashable, Codable {
    case lineOrder
    case priority
    case due
    case status
    case title
}

/// Leaf-only rollup summary preventing parent-child double counting.
public struct TaskGroupRollup: Sendable, Equatable, Hashable, Codable {
    public let groupLabel: String
    public let totalCount: Int
    public let leafCount: Int
    public let doneLeafCount: Int
    public let estimatedMinutesSum: Int
    public let actualMinutesSum: Int

    public init(
        groupLabel: String,
        totalCount: Int,
        leafCount: Int,
        doneLeafCount: Int,
        estimatedMinutesSum: Int,
        actualMinutesSum: Int
    ) {
        self.groupLabel = groupLabel
        self.totalCount = totalCount
        self.leafCount = leafCount
        self.doneLeafCount = doneLeafCount
        self.estimatedMinutesSum = estimatedMinutesSum
        self.actualMinutesSum = actualMinutesSum
    }
}

/// Immutable contiguous snapshot delivered to UI layers (zero main-thread I/O).
public struct TaskGridSnapshot: Sendable, Equatable, Codable {
    public let tasks: [TaskNode]
    public let groups: [TaskGroupRollup]
    public let totalRollup: TaskGroupRollup

    public init(tasks: [TaskNode], groups: [TaskGroupRollup], totalRollup: TaskGroupRollup) {
        self.tasks = tasks
        self.groups = groups
        self.totalRollup = totalRollup
    }
}

/// Contract for the disposable derived SQLite task store (`modules/core/store/`).
public protocol TaskStorePort: Sendable {
    func upsertDocument(_ document: ParsedDocument, fileMtime: Double, contentHash: String) async throws
    func deleteDocument(projectPath: String) async throws
    func queryGrid(filter: TaskFilter, groupBy: TaskGroupKey, sortBy: TaskSortKey) async throws -> TaskGridSnapshot
    func searchFTS(query: String, limit: Int) async throws -> [TaskNode]
    func fetchTask(anchorID: AnchorID) async throws -> TaskNode?
}
