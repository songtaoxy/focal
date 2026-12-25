import Foundation

/// Targeted patch for YAML v2 `TaskManagementMeta` fields (`new*` overrides, `clear*` removes).
public struct TaskManagementPatch: Sendable, Equatable, Hashable, Codable {
    public let newCode: String?
    public let clearCode: Bool
    public let newType: TaskKindType?
    public let clearType: Bool
    public let newSubtype: String?
    public let clearSubtype: Bool
    public let newProgress: Int?
    public let clearProgress: Bool
    public let newProgressMode: ProgressMode?
    public let clearProgressMode: Bool
    public let newWeight: Double?
    public let clearWeight: Bool
    public let newStart: String?
    public let clearStart: Bool
    public let newActualStart: String?
    public let clearActualStart: Bool
    public let newRemainingMinutes: Int?
    public let clearRemainingMinutes: Bool
    public let newOwner: String?
    public let clearOwner: Bool
    public let newMembers: [String]?
    public let newReporter: String?
    public let clearReporter: Bool
    public let newReviewer: [String]?
    public let newWatchers: [String]?
    public let newMilestone: String?
    public let clearMilestone: Bool
    public let newSummary: String?
    public let clearSummary: Bool
    public let newRemark: String?
    public let clearRemark: Bool
    public let newDependsOn: [AnchorID]?
    public let newBlockedReason: String?
    public let clearBlockedReason: Bool
    public let newRisk: RiskLevel?
    public let clearRisk: Bool
    public let newSource: String?
    public let clearSource: Bool
    public let newExternalRef: String?
    public let clearExternalRef: Bool
    public let newSchemaVersion: Int?
    public let clearSchemaVersion: Bool

    public init(
        newCode: String? = nil,
        clearCode: Bool = false,
        newType: TaskKindType? = nil,
        clearType: Bool = false,
        newSubtype: String? = nil,
        clearSubtype: Bool = false,
        newProgress: Int? = nil,
        clearProgress: Bool = false,
        newProgressMode: ProgressMode? = nil,
        clearProgressMode: Bool = false,
        newWeight: Double? = nil,
        clearWeight: Bool = false,
        newStart: String? = nil,
        clearStart: Bool = false,
        newActualStart: String? = nil,
        clearActualStart: Bool = false,
        newRemainingMinutes: Int? = nil,
        clearRemainingMinutes: Bool = false,
        newOwner: String? = nil,
        clearOwner: Bool = false,
        newMembers: [String]? = nil,
        newReporter: String? = nil,
        clearReporter: Bool = false,
        newReviewer: [String]? = nil,
        newWatchers: [String]? = nil,
        newMilestone: String? = nil,
        clearMilestone: Bool = false,
        newSummary: String? = nil,
        clearSummary: Bool = false,
        newRemark: String? = nil,
        clearRemark: Bool = false,
        newDependsOn: [AnchorID]? = nil,
        newBlockedReason: String? = nil,
        clearBlockedReason: Bool = false,
        newRisk: RiskLevel? = nil,
        clearRisk: Bool = false,
        newSource: String? = nil,
        clearSource: Bool = false,
        newExternalRef: String? = nil,
        clearExternalRef: Bool = false,
        newSchemaVersion: Int? = nil,
        clearSchemaVersion: Bool = false
    ) {
        self.newCode = newCode
        self.clearCode = clearCode
        self.newType = newType
        self.clearType = clearType
        self.newSubtype = newSubtype
        self.clearSubtype = clearSubtype
        self.newProgress = newProgress.map(TaskManagementMeta.clampProgress)
        self.clearProgress = clearProgress
        self.newProgressMode = newProgressMode
        self.clearProgressMode = clearProgressMode
        self.newWeight = TaskManagementMeta.normalizeWeight(newWeight)
        self.clearWeight = clearWeight
        self.newStart = newStart
        self.clearStart = clearStart
        self.newActualStart = newActualStart
        self.clearActualStart = clearActualStart
        self.newRemainingMinutes = newRemainingMinutes.map { max(0, $0) }
        self.clearRemainingMinutes = clearRemainingMinutes
        self.newOwner = newOwner
        self.clearOwner = clearOwner
        self.newMembers = newMembers
        self.newReporter = newReporter
        self.clearReporter = clearReporter
        self.newReviewer = newReviewer
        self.newWatchers = newWatchers
        self.newMilestone = newMilestone
        self.clearMilestone = clearMilestone
        self.newSummary = newSummary
        self.clearSummary = clearSummary
        self.newRemark = newRemark
        self.clearRemark = clearRemark
        self.newDependsOn = newDependsOn
        self.newBlockedReason = newBlockedReason
        self.clearBlockedReason = clearBlockedReason
        self.newRisk = newRisk
        self.clearRisk = clearRisk
        self.newSource = newSource
        self.clearSource = clearSource
        self.newExternalRef = newExternalRef
        self.clearExternalRef = clearExternalRef
        self.newSchemaVersion = newSchemaVersion.map { max(1, $0) }
        self.clearSchemaVersion = clearSchemaVersion
    }

    public var isEmpty: Bool {
        newCode == nil && !clearCode && newType == nil && !clearType &&
        newSubtype == nil && !clearSubtype && newProgress == nil && !clearProgress &&
        newProgressMode == nil && !clearProgressMode && newWeight == nil && !clearWeight &&
        newStart == nil && !clearStart && newActualStart == nil && !clearActualStart &&
        newRemainingMinutes == nil && !clearRemainingMinutes &&
        newOwner == nil && !clearOwner && newMembers == nil &&
        newReporter == nil && !clearReporter && newReviewer == nil &&
        newWatchers == nil && newMilestone == nil && !clearMilestone &&
        newSummary == nil && !clearSummary && newRemark == nil && !clearRemark &&
        newDependsOn == nil && newBlockedReason == nil && !clearBlockedReason &&
        newRisk == nil && !clearRisk && newSource == nil && !clearSource &&
        newExternalRef == nil && !clearExternalRef &&
        newSchemaVersion == nil && !clearSchemaVersion
    }

    /// Applies this patch to an existing optional management payload, returning `nil` when empty.
    public func applying(to base: TaskManagementMeta?) -> TaskManagementMeta? {
        let cur = base ?? .empty
        let merged = TaskManagementMeta(
            code: resolve(cur.code, new: newCode, clear: clearCode),
            type: resolve(cur.type, new: newType, clear: clearType),
            subtype: resolve(cur.subtype, new: newSubtype, clear: clearSubtype),
            progress: resolve(cur.progress, new: newProgress, clear: clearProgress),
            progressMode: resolve(cur.progressMode, new: newProgressMode, clear: clearProgressMode),
            weight: resolve(cur.weight, new: newWeight, clear: clearWeight),
            start: resolve(cur.start, new: newStart, clear: clearStart),
            actualStart: resolve(cur.actualStart, new: newActualStart, clear: clearActualStart),
            remainingMinutes: resolve(cur.remainingMinutes, new: newRemainingMinutes, clear: clearRemainingMinutes),
            owner: resolve(cur.owner, new: newOwner, clear: clearOwner),
            members: newMembers ?? cur.members,
            reporter: resolve(cur.reporter, new: newReporter, clear: clearReporter),
            reviewer: newReviewer ?? cur.reviewer,
            watchers: newWatchers ?? cur.watchers,
            milestone: resolve(cur.milestone, new: newMilestone, clear: clearMilestone),
            summary: resolve(cur.summary, new: newSummary, clear: clearSummary),
            remark: resolve(cur.remark, new: newRemark, clear: clearRemark),
            dependsOn: newDependsOn ?? cur.dependsOn,
            blockedReason: resolve(cur.blockedReason, new: newBlockedReason, clear: clearBlockedReason),
            risk: resolve(cur.risk, new: newRisk, clear: clearRisk),
            source: resolve(cur.source, new: newSource, clear: clearSource),
            externalRef: resolve(cur.externalRef, new: newExternalRef, clear: clearExternalRef),
            schemaVersion: resolve(cur.schemaVersion, new: newSchemaVersion, clear: clearSchemaVersion)
        )
        return merged.isEmpty ? nil : merged
    }

    private func resolve<T>(_ current: T?, new: T?, clear: Bool) -> T? {
        if let new { return new }
        if clear { return nil }
        return current
    }
}

public extension TaskFilePatch {
    init(managementPatch: TaskManagementPatch, newUpdated: String? = nil) {
        self.init(newUpdated: newUpdated, managementPatch: managementPatch)
    }

    var hasManagementUpdates: Bool {
        managementPatch.map { !$0.isEmpty } ?? false
    }
}
