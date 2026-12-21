import Foundation

/// Immutable representation of a single Markdown task line and its attached notes.
public struct TaskNode: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: AnchorID { anchorID }

    public let anchorID: AnchorID
    public let projectPath: String
    public let section: String
    public let lineNumber: Int
    public let indentLevel: Int
    public let parentAnchorID: AnchorID?
    public let status: TaskStatus
    public let title: String
    public let notes: [String]
    public let meta: InlineMeta
    public let rawLine: String

    public init(
        anchorID: AnchorID,
        projectPath: String,
        section: String,
        lineNumber: Int,
        indentLevel: Int = 0,
        parentAnchorID: AnchorID? = nil,
        status: TaskStatus,
        title: String,
        notes: [String] = [],
        meta: InlineMeta = .empty,
        rawLine: String = ""
    ) {
        self.anchorID = anchorID
        self.projectPath = projectPath
        self.section = section
        self.lineNumber = lineNumber
        self.indentLevel = indentLevel
        self.parentAnchorID = parentAnchorID
        self.status = status
        self.title = title
        self.notes = notes
        self.meta = meta
        self.rawLine = rawLine
    }
}
