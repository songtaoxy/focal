import Foundation

/// Line ending style preserved losslessly during CST write-backs.
public enum LineEnding: String, Sendable, Equatable, Hashable, Codable {
    case lf = "\n"
    case crlf = "\r\n"
}

/// Metadata parsed from a project file's path and optional YAML frontmatter.
public struct ProjectHeader: Sendable, Equatable, Hashable, Codable {
    public let area: String
    public let slug: String
    public let relativePath: String
    public let title: String
    public let frontmatter: [String: String]
    public let lineEnding: LineEnding
    public let rawFrontmatter: String

    public init(
        area: String,
        slug: String,
        relativePath: String,
        title: String,
        frontmatter: [String: String] = [:],
        lineEnding: LineEnding = .lf,
        rawFrontmatter: String = ""
    ) {
        self.area = area
        self.slug = slug
        self.relativePath = relativePath
        self.title = title
        self.frontmatter = frontmatter
        self.lineEnding = lineEnding
        self.rawFrontmatter = rawFrontmatter
    }
}
