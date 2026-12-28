import Foundation

/// Validation and decoding errors emitted by the declarative `views/*.json` engine.
public enum ViewSpecError: Error, Sendable, Equatable {
    case unsupportedSchemaVersion(Int)
    case invalidID(String)
    case emptyTitle
    case emptyColumns
    case duplicateColumn(String)
    case invalidColumn(String)
    case invalidGroupBy(String)
    case invalidTag(String)
    case decodingFailed(String)
}

/// Declarative filter block inside a `views/*.json` specification.
public struct ViewFilterSpec: Sendable, Equatable, Hashable, Codable {
    public let statuses: [TaskStatus]?
    public let priorities: [Priority]?
    public let tags: [String]?
    public let projectPathPrefix: String?
    public let searchQuery: String?
    public let includePrivate: Bool

    public init(
        statuses: [TaskStatus]? = nil,
        priorities: [Priority]? = nil,
        tags: [String]? = nil,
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

    private enum CodingKeys: String, CodingKey {
        case statuses, priorities, tags, projectPathPrefix, searchQuery, includePrivate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.statuses = try c.decodeIfPresent([TaskStatus].self, forKey: .statuses)
        self.priorities = try c.decodeIfPresent([Priority].self, forKey: .priorities)
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags)
        self.projectPathPrefix = try c.decodeIfPresent(String.self, forKey: .projectPathPrefix)
        self.searchQuery = try c.decodeIfPresent(String.self, forKey: .searchQuery)
        self.includePrivate = try c.decodeIfPresent(Bool.self, forKey: .includePrivate) ?? true
    }

    public func toTaskFilter() -> TaskFilter {
        TaskFilter(
            statuses: statuses.map(Set.init),
            priorities: priorities.map(Set.init),
            tags: tags.map(Set.init),
            projectPathPrefix: projectPathPrefix,
            searchQuery: searchQuery,
            includePrivate: includePrivate
        )
    }
}

/// String-backed grouping selector supporting standard keys and `custom:<column>`.
public enum ViewGroupSpec: Sendable, Equatable, Hashable, Codable {
    case none
    case status
    case priority
    case project
    case section
    case custom(String)

    public static let customPrefix = "custom:"

    public var rawValue: String {
        switch self {
        case .none: return "none"
        case .status: return "status"
        case .priority: return "priority"
        case .project: return "project"
        case .section: return "section"
        case .custom(let column): return "\(Self.customPrefix)\(column)"
        }
    }

    public var asTaskGroupKey: TaskGroupKey {
        switch self {
        case .none: return .none
        case .status: return .status
        case .priority: return .priority
        case .project: return .project
        case .section: return .section
        case .custom(let column): return .customColumn(column)
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case "none": self = .none
        case "status": self = .status
        case "priority": self = .priority
        case "project": self = .project
        case "section": self = .section
        default:
            guard rawValue.hasPrefix(Self.customPrefix) else { return nil }
            let column = String(rawValue.dropFirst(Self.customPrefix.count))
            guard Self.isValidCustomColumnName(column) else { return nil }
            self = .custom(column)
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let parsed = Self(rawValue: raw) else {
            throw ViewSpecError.invalidGroupBy(raw)
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func isValidCustomColumnName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return name.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) ||
            (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x2D
        }
    }
}

/// Strongly typed declarative view contract matching `ais/schemas/view-spec.schema.json`.
public struct ViewSpec: Sendable, Equatable, Hashable, Codable, Identifiable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let id: String
    public let title: String
    public let filter: ViewFilterSpec
    public let groupBy: ViewGroupSpec
    public let sortBy: TaskSortKey
    public let columns: [String]
    public let showLeafRollup: Bool

    public init(
        schemaVersion: Int = ViewSpec.currentSchemaVersion,
        id: String,
        title: String,
        filter: ViewFilterSpec = ViewFilterSpec(),
        groupBy: ViewGroupSpec = .none,
        sortBy: TaskSortKey = .lineOrder,
        columns: [String],
        showLeafRollup: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.title = title
        self.filter = filter
        self.groupBy = groupBy
        self.sortBy = sortBy
        self.columns = columns
        self.showLeafRollup = showLeafRollup
    }

    /// Validates all structural and domain invariants beyond raw JSON decoding.
    public func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ViewSpecError.unsupportedSchemaVersion(schemaVersion)
        }
        guard Self.isValidID(id) else {
            throw ViewSpecError.invalidID(id)
        }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ViewSpecError.emptyTitle
        }
        guard !columns.isEmpty else {
            throw ViewSpecError.emptyColumns
        }
        var seenColumns = Set<String>()
        seenColumns.reserveCapacity(columns.count)
        for col in columns {
            guard !col.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ViewSpecError.invalidColumn(col)
            }
            if !seenColumns.insert(col).inserted {
                throw ViewSpecError.duplicateColumn(col)
            }
        }
        if case .custom(let name) = groupBy, !ViewGroupSpec.isValidCustomColumnName(name) {
            throw ViewSpecError.invalidGroupBy(groupBy.rawValue)
        }
        if let tags = filter.tags {
            for tag in tags where tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ViewSpecError.invalidTag(tag)
            }
        }
    }

    public static func decode(from data: Data) throws -> ViewSpec {
        let spec: ViewSpec
        do {
            spec = try JSONDecoder().decode(ViewSpec.self, from: data)
        } catch let error as ViewSpecError {
            throw error
        } catch {
            throw ViewSpecError.decodingFailed(String(describing: error))
        }
        try spec.validate()
        return spec
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    private static func isValidID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard let first = bytes.first, isLowerAlnum(first) else { return false }
        return bytes.allSatisfy { isLowerAlnum($0) || $0 == 0x2D }
    }

    private static func isLowerAlnum(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A)
    }

    public static let defaultAllTasks = ViewSpec(
        id: "all-tasks",
        title: "All Tasks",
        filter: ViewFilterSpec(includePrivate: true),
        groupBy: .project,
        sortBy: .due,
        columns: ["status", "title", "priority", "owner", "progress", "risk", "due", "est", "act", "project"],
        showLeafRollup: true
    )

    public static let defaultTodayFocus = ViewSpec(
        id: "today-focus",
        title: "Today Focus",
        filter: ViewFilterSpec(statuses: [.todo, .doing, .blocked], includePrivate: true),
        groupBy: .priority,
        sortBy: .due,
        columns: ["status", "title", "priority", "owner", "progress", "risk", "due", "est", "act", "module"],
        showLeafRollup: true
    )

    public static let defaultInboxTriage = ViewSpec(
        id: "inbox-triage",
        title: "Inbox Triage",
        filter: ViewFilterSpec(statuses: [.todo], projectPathPrefix: "inbox", includePrivate: true),
        groupBy: .project,
        sortBy: .lineOrder,
        columns: ["status", "title", "priority", "tags", "due", "project"],
        showLeafRollup: false
    )

    public static let defaultBlockedRadar = ViewSpec(
        id: "blocked-radar",
        title: "Blocked Radar",
        filter: ViewFilterSpec(statuses: [.blocked], includePrivate: true),
        groupBy: .project,
        sortBy: .priority,
        columns: ["status", "title", "priority", "owner", "blocked_reason", "risk", "due", "project", "section"],
        showLeafRollup: true
    )

    public static let defaultWeeklyDone = ViewSpec(
        id: "weekly-done",
        title: "Weekly Done",
        filter: ViewFilterSpec(statuses: [.done], includePrivate: true),
        groupBy: .section,
        sortBy: .due,
        columns: ["status", "title", "due", "est", "act", "project"],
        showLeafRollup: true
    )

    public static let builtInDefaults: [ViewSpec] = [
        defaultAllTasks,
        defaultBlockedRadar,
        defaultInboxTriage,
        defaultTodayFocus,
        defaultWeeklyDone,
    ]
}
