import Foundation

/// Cold optional metadata fields allocated only when non-default values are present.
@usableFromInline
final class InlineMetaExtras: Sendable, Equatable, Hashable {
    @usableFromInline let scheduled: String?
    @usableFromInline let done: String?
    @usableFromInline let remind: String?
    @usableFromInline let recurrence: String?
    @usableFromInline let estOverflow: Int?
    @usableFromInline let actOverflow: Int?
    @usableFromInline let management: TaskManagementMeta?

    @usableFromInline
    init(
        scheduled: String?,
        done: String?,
        remind: String?,
        recurrence: String?,
        estOverflow: Int?,
        actOverflow: Int?,
        management: TaskManagementMeta? = nil
    ) {
        self.scheduled = scheduled
        self.done = done
        self.remind = remind
        self.recurrence = recurrence
        self.estOverflow = estOverflow
        self.actOverflow = actOverflow
        self.management = management
    }

    @usableFromInline
    static func == (lhs: InlineMetaExtras, rhs: InlineMetaExtras) -> Bool {
        lhs.scheduled == rhs.scheduled &&
        lhs.done == rhs.done &&
        lhs.remind == rhs.remind &&
        lhs.recurrence == rhs.recurrence &&
        lhs.estOverflow == rhs.estOverflow &&
        lhs.actOverflow == rhs.actOverflow &&
        lhs.management == rhs.management
    }

    @usableFromInline
    func hash(into hasher: inout Hasher) {
        hasher.combine(scheduled)
        hasher.combine(done)
        hasher.combine(remind)
        hasher.combine(recurrence)
        hasher.combine(estOverflow)
        hasher.combine(actOverflow)
        hasher.combine(management)
    }
}

/// Strongly typed inline metadata tokens defined in CHARTER.md §4 (compact 56B hot layout).
public struct InlineMeta: Sendable, Equatable, Hashable, Codable {
    public static let privacyMarkers: Set<String> = ["#private", "@local"]

    @usableFromInline static let absentMinutes: Int32 = Int32.min

    public let tags: [String]
    public let customColumns: [String: String]
    public let due: String?
    @usableFromInline let extras: InlineMetaExtras?
    @usableFromInline let estRaw: Int32
    @usableFromInline let actRaw: Int32
    public let priority: Priority?
    public let isPrivate: Bool

    @inlinable public var scheduled: String? { extras?.scheduled }
    @inlinable public var done: String? { extras?.done }
    @inlinable public var remind: String? { extras?.remind }
    @inlinable public var recurrence: String? { extras?.recurrence }
    @inlinable public var management: TaskManagementMeta? { extras?.management }

    @inlinable public var estimatedMinutes: Int? {
        if estRaw != Self.absentMinutes { return Int(estRaw) }
        return extras?.estOverflow
    }

    @inlinable public var actualMinutes: Int? {
        if actRaw != Self.absentMinutes { return Int(actRaw) }
        return extras?.actOverflow
    }

    private enum CodingKeys: String, CodingKey {
        case priority, tags, isPrivate, due, scheduled, done
        case remind, estimatedMinutes, actualMinutes, recurrence, customColumns, management
    }

    @inlinable
    public init(
        priority: Priority? = nil,
        tags: [String] = [],
        isPrivate: Bool = false,
        due: String? = nil,
        scheduled: String? = nil,
        done: String? = nil,
        remind: String? = nil,
        estimatedMinutes: Int? = nil,
        actualMinutes: Int? = nil,
        recurrence: String? = nil,
        customColumns: [String: String] = [:],
        management: TaskManagementMeta? = nil
    ) {
        self.priority = priority
        self.tags = tags
        self.isPrivate = isPrivate
        self.due = due
        self.customColumns = customColumns

        var estOverflow: Int? = nil
        if let est = estimatedMinutes {
            if est > Int(Int32.min) && est <= Int(Int32.max) {
                self.estRaw = Int32(est)
            } else {
                self.estRaw = Self.absentMinutes
                estOverflow = est
            }
        } else {
            self.estRaw = Self.absentMinutes
        }

        var actOverflow: Int? = nil
        if let act = actualMinutes {
            if act > Int(Int32.min) && act <= Int(Int32.max) {
                self.actRaw = Int32(act)
            } else {
                self.actRaw = Self.absentMinutes
                actOverflow = act
            }
        } else {
            self.actRaw = Self.absentMinutes
        }

        let normalizedManagement = (management?.isEmpty == true) ? nil : management
        if scheduled == nil && done == nil && remind == nil && recurrence == nil &&
           estOverflow == nil && actOverflow == nil && normalizedManagement == nil {
            self.extras = nil
        } else {
            self.extras = InlineMetaExtras(
                scheduled: scheduled, done: done, remind: remind, recurrence: recurrence,
                estOverflow: estOverflow, actOverflow: actOverflow,
                management: normalizedManagement
            )
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            priority: try c.decodeIfPresent(Priority.self, forKey: .priority),
            tags: try c.decode([String].self, forKey: .tags),
            isPrivate: try c.decode(Bool.self, forKey: .isPrivate),
            due: try c.decodeIfPresent(String.self, forKey: .due),
            scheduled: try c.decodeIfPresent(String.self, forKey: .scheduled),
            done: try c.decodeIfPresent(String.self, forKey: .done),
            remind: try c.decodeIfPresent(String.self, forKey: .remind),
            estimatedMinutes: try c.decodeIfPresent(Int.self, forKey: .estimatedMinutes),
            actualMinutes: try c.decodeIfPresent(Int.self, forKey: .actualMinutes),
            recurrence: try c.decodeIfPresent(String.self, forKey: .recurrence),
            customColumns: try c.decode([String: String].self, forKey: .customColumns),
            management: try c.decodeIfPresent(TaskManagementMeta.self, forKey: .management)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(priority, forKey: .priority)
        try c.encode(tags, forKey: .tags)
        try c.encode(isPrivate, forKey: .isPrivate)
        try c.encodeIfPresent(due, forKey: .due)
        try c.encodeIfPresent(scheduled, forKey: .scheduled)
        try c.encodeIfPresent(done, forKey: .done)
        try c.encodeIfPresent(remind, forKey: .remind)
        try c.encodeIfPresent(estimatedMinutes, forKey: .estimatedMinutes)
        try c.encodeIfPresent(actualMinutes, forKey: .actualMinutes)
        try c.encodeIfPresent(recurrence, forKey: .recurrence)
        try c.encode(customColumns, forKey: .customColumns)
        try c.encodeIfPresent(management, forKey: .management)
    }

    /// True when task must trip the physical network/AI circuit breaker.
    public var requiresPrivacyCircuitBreaker: Bool {
        if isPrivate { return true }
        for tag in tags where Self.privacyMarkers.contains(tag.lowercased()) {
            return true
        }
        return false
    }

    public static let empty = InlineMeta()
}
