import Foundation

/// Targeted lossless line patch referencing a task by its stable `AnchorID`.
public struct TaskLinePatch: Sendable, Equatable, Hashable, Codable {
    public let anchorID: AnchorID
    public let newStatus: TaskStatus?
    public let newTitle: String?
    public let newPriority: Priority?
    public let clearPriority: Bool
    public let newDue: String?
    public let clearDue: Bool
    public let newDone: String?
    public let clearDone: Bool
    public let newEstimatedMinutes: Int?
    public let clearEstimatedMinutes: Bool
    public let newActualMinutes: Int?
    public let clearActualMinutes: Bool
    public let newTags: [String]?
    public let customColumnUpdates: [String: String?]

    public init(
        anchorID: AnchorID,
        newStatus: TaskStatus? = nil,
        newTitle: String? = nil,
        newPriority: Priority? = nil,
        clearPriority: Bool = false,
        newDue: String? = nil,
        clearDue: Bool = false,
        newDone: String? = nil,
        clearDone: Bool = false,
        newEstimatedMinutes: Int? = nil,
        clearEstimatedMinutes: Bool = false,
        newActualMinutes: Int? = nil,
        clearActualMinutes: Bool = false,
        newTags: [String]? = nil,
        customColumnUpdates: [String: String?] = [:]
    ) {
        self.anchorID = anchorID
        self.newStatus = newStatus
        self.newTitle = newTitle
        self.newPriority = newPriority
        self.clearPriority = clearPriority
        self.newDue = newDue
        self.clearDue = clearDue
        self.newDone = newDone
        self.clearDone = clearDone
        self.newEstimatedMinutes = newEstimatedMinutes
        self.clearEstimatedMinutes = clearEstimatedMinutes
        self.newActualMinutes = newActualMinutes
        self.clearActualMinutes = clearActualMinutes
        self.newTags = newTags
        self.customColumnUpdates = customColumnUpdates
    }
}

/// Errors emitted by lossless codec parsing or patching operations.
public enum CodecError: Error, Sendable, Equatable {
    case anchorNotFound(AnchorID)
    case anchorRemovalForbidden(AnchorID)
    case invalidUTF8
}

/// Contract for zero-alloc UTF-8 Markdown scanning and lossless CST patching.
public protocol CodecPort: Sendable {
    func parseDocument(utf8: Data, projectPath: String) throws -> ParsedDocument
    func applyPatches(_ patches: [TaskLinePatch], to utf8: Data) throws -> Data
    func generateAnchorID() -> AnchorID
}
