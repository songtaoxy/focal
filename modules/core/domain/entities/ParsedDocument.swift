import Foundation

/// A `## Section` heading range inside a parsed Markdown project file.
public struct DocumentSection: Sendable, Equatable, Hashable, Codable {
    public let title: String
    public let lineNumber: Int

    public init(title: String, lineNumber: Int) {
        self.title = title
        self.lineNumber = lineNumber
    }
}

/// Complete immutable result of a single-pass UTF-8 Markdown parse.
public struct ParsedDocument: Sendable, Equatable, Codable {
    public let header: ProjectHeader
    public let sections: [DocumentSection]
    public let tasks: [TaskNode]
    public let lineCount: Int
    public let lineEnding: LineEnding

    public init(
        header: ProjectHeader,
        sections: [DocumentSection],
        tasks: [TaskNode],
        lineCount: Int,
        lineEnding: LineEnding
    ) {
        self.header = header
        self.sections = sections
        self.tasks = tasks
        self.lineCount = lineCount
        self.lineEnding = lineEnding
    }
}
