import Foundation

/// Strongly typed inline metadata tokens defined in CHARTER.md §4.
public struct InlineMeta: Sendable, Equatable, Hashable, Codable {
    public static let privacyMarkers: Set<String> = ["#private", "@local"]

    public let priority: Priority?
    public let tags: [String]
    public let isPrivate: Bool
    public let due: String?
    public let scheduled: String?
    public let done: String?
    public let remind: String?
    public let estimatedMinutes: Int?
    public let actualMinutes: Int?
    public let recurrence: String?
    public let customColumns: [String: String]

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
        customColumns: [String: String] = [:]
    ) {
        self.priority = priority
        self.tags = tags
        self.isPrivate = isPrivate
        self.due = due
        self.scheduled = scheduled
        self.done = done
        self.remind = remind
        self.estimatedMinutes = estimatedMinutes
        self.actualMinutes = actualMinutes
        self.recurrence = recurrence
        self.customColumns = customColumns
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
