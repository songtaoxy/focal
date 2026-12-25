import Foundation

/// Canonical task kind values from `ais/schemas/task-frontmatter.schema.json`.
public enum TaskKindType: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case epic
    case milestone
    case feature
    case task
    case bug
    case research
    case ops
    case meeting
    case doc
}

/// Parent progress calculation strategy for task and project Rollup.
public enum ProgressMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case auto
    case manual
}

/// Risk level shared by task and project YAML v2 frontmatter.
public enum RiskLevel: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case low
    case medium
    case high
}

/// Cold YAML v2 management metadata attached to `InlineMetaExtras` on demand.
public struct TaskManagementMeta: Sendable, Equatable, Hashable, Codable {
    public static let currentSchemaVersion = 2
    public static let empty = TaskManagementMeta()

    public let code: String?
    public let type: TaskKindType?
    public let subtype: String?
    public let progress: Int?
    public let progressMode: ProgressMode?
    public let weight: Double?
    public let start: String?
    public let actualStart: String?
    public let remainingMinutes: Int?
    public let owner: String?
    public let members: [String]
    public let reporter: String?
    public let reviewer: [String]
    public let watchers: [String]
    public let milestone: String?
    public let summary: String?
    public let remark: String?
    public let dependsOn: [AnchorID]
    public let blockedReason: String?
    public let risk: RiskLevel?
    public let source: String?
    public let externalRef: String?
    public let schemaVersion: Int?

    public init(
        code: String? = nil,
        type: TaskKindType? = nil,
        subtype: String? = nil,
        progress: Int? = nil,
        progressMode: ProgressMode? = nil,
        weight: Double? = nil,
        start: String? = nil,
        actualStart: String? = nil,
        remainingMinutes: Int? = nil,
        owner: String? = nil,
        members: [String] = [],
        reporter: String? = nil,
        reviewer: [String] = [],
        watchers: [String] = [],
        milestone: String? = nil,
        summary: String? = nil,
        remark: String? = nil,
        dependsOn: [AnchorID] = [],
        blockedReason: String? = nil,
        risk: RiskLevel? = nil,
        source: String? = nil,
        externalRef: String? = nil,
        schemaVersion: Int? = nil
    ) {
        self.code = code
        self.type = type
        self.subtype = subtype
        self.progress = progress.map(Self.clampProgress)
        self.progressMode = progressMode
        self.weight = Self.normalizeWeight(weight)
        self.start = start
        self.actualStart = actualStart
        self.remainingMinutes = remainingMinutes.map { max(0, $0) }
        self.owner = owner
        self.members = members
        self.reporter = reporter
        self.reviewer = reviewer
        self.watchers = watchers
        self.milestone = milestone
        self.summary = summary
        self.remark = remark
        self.dependsOn = dependsOn
        self.blockedReason = blockedReason
        self.risk = risk
        self.source = source
        self.externalRef = externalRef
        self.schemaVersion = schemaVersion.map { max(1, $0) }
    }

    public static func clampProgress(_ value: Int) -> Int {
        min(100, max(0, value))
    }

    public static func normalizeWeight(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    public var isEmpty: Bool {
        code == nil && type == nil && subtype == nil && progress == nil &&
        progressMode == nil && weight == nil && start == nil && actualStart == nil &&
        remainingMinutes == nil && owner == nil && members.isEmpty &&
        reporter == nil && reviewer.isEmpty && watchers.isEmpty &&
        milestone == nil && summary == nil && remark == nil &&
        dependsOn.isEmpty && blockedReason == nil && risk == nil &&
        source == nil && externalRef == nil && schemaVersion == nil
    }

    public var effectiveType: TaskKindType { type ?? .task }
    public var effectiveProgressMode: ProgressMode { progressMode ?? .auto }
    public var effectiveWeight: Double { weight ?? 1.0 }
    public var effectiveSchemaVersion: Int { schemaVersion ?? 1 }

    /// Computes effective leaf progress following `x-focal-rollup.leafProgressRule`.
    public func effectiveProgress(for status: TaskStatus) -> Int {
        if status == .done { return 100 }
        return Self.clampProgress(progress ?? 0)
    }

    private enum CodingKeys: String, CodingKey {
        case code, type, subtype, progress, progressMode, weight, start, actualStart
        case remainingMinutes, owner, members, reporter, reviewer, watchers
        case milestone, summary, remark, dependsOn, blockedReason, risk
        case source, externalRef, schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedReviewer: [String]
        if let list = try? c.decodeIfPresent([String].self, forKey: .reviewer) {
            decodedReviewer = list
        } else if let single = try c.decodeIfPresent(String.self, forKey: .reviewer) {
            decodedReviewer = [single]
        } else {
            decodedReviewer = []
        }
        self.init(
            code: try c.decodeIfPresent(String.self, forKey: .code),
            type: try c.decodeIfPresent(TaskKindType.self, forKey: .type),
            subtype: try c.decodeIfPresent(String.self, forKey: .subtype),
            progress: try c.decodeIfPresent(Int.self, forKey: .progress),
            progressMode: try c.decodeIfPresent(ProgressMode.self, forKey: .progressMode),
            weight: try c.decodeIfPresent(Double.self, forKey: .weight),
            start: try c.decodeIfPresent(String.self, forKey: .start),
            actualStart: try c.decodeIfPresent(String.self, forKey: .actualStart),
            remainingMinutes: try c.decodeIfPresent(Int.self, forKey: .remainingMinutes),
            owner: try c.decodeIfPresent(String.self, forKey: .owner),
            members: try c.decodeIfPresent([String].self, forKey: .members) ?? [],
            reporter: try c.decodeIfPresent(String.self, forKey: .reporter),
            reviewer: decodedReviewer,
            watchers: try c.decodeIfPresent([String].self, forKey: .watchers) ?? [],
            milestone: try c.decodeIfPresent(String.self, forKey: .milestone),
            summary: try c.decodeIfPresent(String.self, forKey: .summary),
            remark: try c.decodeIfPresent(String.self, forKey: .remark),
            dependsOn: try c.decodeIfPresent([AnchorID].self, forKey: .dependsOn) ?? [],
            blockedReason: try c.decodeIfPresent(String.self, forKey: .blockedReason),
            risk: try c.decodeIfPresent(RiskLevel.self, forKey: .risk),
            source: try c.decodeIfPresent(String.self, forKey: .source),
            externalRef: try c.decodeIfPresent(String.self, forKey: .externalRef),
            schemaVersion: try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encodeIfPresent(type, forKey: .type)
        try c.encodeIfPresent(subtype, forKey: .subtype)
        try c.encodeIfPresent(progress, forKey: .progress)
        try c.encodeIfPresent(progressMode, forKey: .progressMode)
        try c.encodeIfPresent(weight, forKey: .weight)
        try c.encodeIfPresent(start, forKey: .start)
        try c.encodeIfPresent(actualStart, forKey: .actualStart)
        try c.encodeIfPresent(remainingMinutes, forKey: .remainingMinutes)
        try c.encodeIfPresent(owner, forKey: .owner)
        if !members.isEmpty { try c.encode(members, forKey: .members) }
        try c.encodeIfPresent(reporter, forKey: .reporter)
        if !reviewer.isEmpty { try c.encode(reviewer, forKey: .reviewer) }
        if !watchers.isEmpty { try c.encode(watchers, forKey: .watchers) }
        try c.encodeIfPresent(milestone, forKey: .milestone)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encodeIfPresent(remark, forKey: .remark)
        if !dependsOn.isEmpty { try c.encode(dependsOn, forKey: .dependsOn) }
        try c.encodeIfPresent(blockedReason, forKey: .blockedReason)
        try c.encodeIfPresent(risk, forKey: .risk)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(externalRef, forKey: .externalRef)
        try c.encodeIfPresent(schemaVersion, forKey: .schemaVersion)
    }
}
