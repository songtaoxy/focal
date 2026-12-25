import Foundation

/// YAML v2 management metadata mapped from `focal_project.md` (`ais/schemas/project-frontmatter.schema.json`).
public struct ProjectManagementMeta: Sendable, Equatable, Hashable, Codable {
    public static let currentSchemaVersion = 2
    public static let empty = ProjectManagementMeta()

    public let schemaVersion: Int?
    public let code: String?
    public let type: String?
    public let subtype: String?
    public let priority: Priority?
    public let tags: [String]
    public let owner: String?
    public let members: [String]
    public let sponsor: String?
    public let start: String?
    public let due: String?
    public let done: String?
    public let budgetEstMinutes: Int?
    public let weight: Double?
    public let progress: Int?
    public let progressMode: ProgressMode?
    public let summary: String?
    public let remark: String?
    public let risk: RiskLevel?
    public let sections: [String]
    public let taskCodePrefix: String?
    public let isPrivate: Bool
    public let created: String?
    public let updated: String?
    public let custom: [String: String]

    public init(
        schemaVersion: Int? = nil,
        code: String? = nil,
        type: String? = nil,
        subtype: String? = nil,
        priority: Priority? = nil,
        tags: [String] = [],
        owner: String? = nil,
        members: [String] = [],
        sponsor: String? = nil,
        start: String? = nil,
        due: String? = nil,
        done: String? = nil,
        budgetEstMinutes: Int? = nil,
        weight: Double? = nil,
        progress: Int? = nil,
        progressMode: ProgressMode? = nil,
        summary: String? = nil,
        remark: String? = nil,
        risk: RiskLevel? = nil,
        sections: [String] = [],
        taskCodePrefix: String? = nil,
        isPrivate: Bool = false,
        created: String? = nil,
        updated: String? = nil,
        custom: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion.map { max(1, $0) }
        self.code = code
        self.type = type
        self.subtype = subtype
        self.priority = priority
        self.tags = tags
        self.owner = owner
        self.members = members
        self.sponsor = sponsor
        self.start = start
        self.due = due
        self.done = done
        self.budgetEstMinutes = budgetEstMinutes.map { max(0, $0) }
        self.weight = TaskManagementMeta.normalizeWeight(weight)
        self.progress = progress.map(TaskManagementMeta.clampProgress)
        self.progressMode = progressMode
        self.summary = summary
        self.remark = remark
        self.risk = risk
        self.sections = sections
        self.taskCodePrefix = taskCodePrefix
        self.isPrivate = isPrivate
        self.created = created
        self.updated = updated
        self.custom = custom
    }

    public var isEmpty: Bool {
        schemaVersion == nil && code == nil && type == nil && subtype == nil &&
        priority == nil && tags.isEmpty && owner == nil && members.isEmpty &&
        sponsor == nil && start == nil && due == nil && done == nil &&
        budgetEstMinutes == nil && weight == nil && progress == nil &&
        progressMode == nil && summary == nil && remark == nil && risk == nil &&
        sections.isEmpty && taskCodePrefix == nil && !isPrivate &&
        created == nil && updated == nil && custom.isEmpty
    }

    public var effectiveSchemaVersion: Int { schemaVersion ?? 1 }
    public var effectiveType: String { type ?? "project" }
    public var effectiveWeight: Double { weight ?? 1.0 }
    public var effectiveProgressMode: ProgressMode { progressMode ?? .auto }
    public var effectiveTaskCodePrefix: String? { taskCodePrefix ?? code }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, code, type, subtype, priority, tags, owner, members
        case sponsor, start, due, done, budgetEstMinutes, weight, progress
        case progressMode, summary, remark, risk, sections, taskCodePrefix
        case isPrivate, created, updated, custom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try c.decodeIfPresent(Int.self, forKey: .schemaVersion),
            code: try c.decodeIfPresent(String.self, forKey: .code),
            type: try c.decodeIfPresent(String.self, forKey: .type),
            subtype: try c.decodeIfPresent(String.self, forKey: .subtype),
            priority: try c.decodeIfPresent(Priority.self, forKey: .priority),
            tags: try c.decodeIfPresent([String].self, forKey: .tags) ?? [],
            owner: try c.decodeIfPresent(String.self, forKey: .owner),
            members: try c.decodeIfPresent([String].self, forKey: .members) ?? [],
            sponsor: try c.decodeIfPresent(String.self, forKey: .sponsor),
            start: try c.decodeIfPresent(String.self, forKey: .start),
            due: try c.decodeIfPresent(String.self, forKey: .due),
            done: try c.decodeIfPresent(String.self, forKey: .done),
            budgetEstMinutes: try c.decodeIfPresent(Int.self, forKey: .budgetEstMinutes),
            weight: try c.decodeIfPresent(Double.self, forKey: .weight),
            progress: try c.decodeIfPresent(Int.self, forKey: .progress),
            progressMode: try c.decodeIfPresent(ProgressMode.self, forKey: .progressMode),
            summary: try c.decodeIfPresent(String.self, forKey: .summary),
            remark: try c.decodeIfPresent(String.self, forKey: .remark),
            risk: try c.decodeIfPresent(RiskLevel.self, forKey: .risk),
            sections: try c.decodeIfPresent([String].self, forKey: .sections) ?? [],
            taskCodePrefix: try c.decodeIfPresent(String.self, forKey: .taskCodePrefix),
            isPrivate: try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false,
            created: try c.decodeIfPresent(String.self, forKey: .created),
            updated: try c.decodeIfPresent(String.self, forKey: .updated),
            custom: try c.decodeIfPresent([String: String].self, forKey: .custom) ?? [:]
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(schemaVersion, forKey: .schemaVersion)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(subtype, forKey: .subtype)
        try c.encodeIfPresent(priority, forKey: .priority)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        try c.encodeIfPresent(owner, forKey: .owner)
        if !members.isEmpty { try c.encode(members, forKey: .members) }
        try c.encodeIfPresent(sponsor, forKey: .sponsor)
        try c.encodeIfPresent(start, forKey: .start)
        try c.encodeIfPresent(due, forKey: .due)
        try c.encodeIfPresent(done, forKey: .done)
        try c.encodeIfPresent(budgetEstMinutes, forKey: .budgetEstMinutes)
        try c.encodeIfPresent(weight, forKey: .weight)
        try c.encodeIfPresent(progress, forKey: .progress)
        try c.encodeIfPresent(progressMode, forKey: .progressMode)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(remark, forKey: .remark)
        try c.encodeIfPresent(risk, forKey: .risk)
        if !sections.isEmpty { try c.encode(sections, forKey: .sections) }
        try c.encodeIfPresent(taskCodePrefix, forKey: .taskCodePrefix)
        if isPrivate { try c.encode(true, forKey: .isPrivate) }
        try c.encodeIfPresent(created, forKey: .created)
        try c.encodeIfPresent(updated, forKey: .updated)
        if !custom.isEmpty { try c.encode(custom, forKey: .custom) }
    }
}
