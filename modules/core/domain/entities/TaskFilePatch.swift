import Foundation

/// Targeted lossless YAML Frontmatter patch for a Path C single-task `.md` file (body untouched unless requested).
public struct TaskFilePatch: Sendable, Equatable, Hashable, Codable {
    public let newTitle: String?
    public let newStatus: TaskStatus?
    public let newParent: AnchorID??
    public let newSection: String?
    public let newOrderKey: String?
    public let newPriority: Priority?
    public let clearPriority: Bool
    public let newTags: [String]?
    public let newIsPrivate: Bool?
    public let newDue: String?
    public let clearDue: Bool
    public let newScheduled: String?
    public let clearScheduled: Bool
    public let newDone: String?
    public let clearDone: Bool
    public let newRemind: String?
    public let clearRemind: Bool
    public let newEstimatedMinutes: Int?
    public let clearEstimatedMinutes: Bool
    public let newActualMinutes: Int?
    public let clearActualMinutes: Bool
    public let newRecurrence: String?
    public let clearRecurrence: Bool
    public let customColumnUpdates: [String: String?]
    public let newArchivedFrom: String?
    public let clearArchivedFrom: Bool
    public let newBodyMarkdown: String?
    public let newUpdated: String?
    public let managementPatch: TaskManagementPatch?

    public init(
        newTitle: String? = nil,
        newStatus: TaskStatus? = nil,
        newParent: AnchorID?? = nil,
        newSection: String? = nil,
        newOrderKey: String? = nil,
        newPriority: Priority? = nil,
        clearPriority: Bool = false,
        newTags: [String]? = nil,
        newIsPrivate: Bool? = nil,
        newDue: String? = nil,
        clearDue: Bool = false,
        newScheduled: String? = nil,
        clearScheduled: Bool = false,
        newDone: String? = nil,
        clearDone: Bool = false,
        newRemind: String? = nil,
        clearRemind: Bool = false,
        newEstimatedMinutes: Int? = nil,
        clearEstimatedMinutes: Bool = false,
        newActualMinutes: Int? = nil,
        clearActualMinutes: Bool = false,
        newRecurrence: String? = nil,
        clearRecurrence: Bool = false,
        customColumnUpdates: [String: String?] = [:],
        newArchivedFrom: String? = nil,
        clearArchivedFrom: Bool = false,
        newBodyMarkdown: String? = nil,
        newUpdated: String? = nil,
        managementPatch: TaskManagementPatch? = nil
    ) {
        self.newTitle = newTitle
        self.newStatus = newStatus
        self.newParent = newParent
        self.newSection = newSection
        self.newOrderKey = newOrderKey
        self.newPriority = newPriority
        self.clearPriority = clearPriority
        self.newTags = newTags
        self.newIsPrivate = newIsPrivate
        self.newDue = newDue
        self.clearDue = clearDue
        self.newScheduled = newScheduled
        self.clearScheduled = clearScheduled
        self.newDone = newDone
        self.clearDone = clearDone
        self.newRemind = newRemind
        self.clearRemind = clearRemind
        self.newEstimatedMinutes = newEstimatedMinutes
        self.clearEstimatedMinutes = clearEstimatedMinutes
        self.newActualMinutes = newActualMinutes
        self.clearActualMinutes = clearActualMinutes
        self.newRecurrence = newRecurrence
        self.clearRecurrence = clearRecurrence
        self.customColumnUpdates = customColumnUpdates
        self.newArchivedFrom = newArchivedFrom
        self.clearArchivedFrom = clearArchivedFrom
        self.newBodyMarkdown = newBodyMarkdown
        self.newUpdated = newUpdated
        self.managementPatch = managementPatch
    }
}
