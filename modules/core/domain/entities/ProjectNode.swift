import Foundation

/// Hierarchical project directory node mapped to `areas/<path...>` (with optional `_project.md`).
public struct ProjectNode: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: String { projectPath }

    public let projectPath: String
    public let parentPath: String?
    public let depth: Int
    public let slug: String
    public let title: String
    public let status: String
    public let orderKey: String
    public let icon: String?
    public let customColumns: [String]
    public let bodyMarkdown: String
    public let hasMetaFile: Bool
    public let metaMtime: Double
    public let frontmatter: [String: String]
    public let lineEnding: LineEnding
    public let rawFrontmatter: String
    public let projectID: String?
    public let parentProjectID: String?
    public let mountID: String?
    public let recordKind: FocalRecordKind
    public let management: ProjectManagementMeta?

    public init(
        projectPath: String,
        parentPath: String? = nil,
        depth: Int? = nil,
        slug: String? = nil,
        title: String? = nil,
        status: String = "active",
        orderKey: String = "a0",
        icon: String? = nil,
        customColumns: [String] = [],
        bodyMarkdown: String = "",
        hasMetaFile: Bool = false,
        metaMtime: Double = 0,
        frontmatter: [String: String] = [:],
        lineEnding: LineEnding = .lf,
        rawFrontmatter: String = "",
        projectID: String? = nil,
        parentProjectID: String? = nil,
        mountID: String? = nil,
        recordKind: FocalRecordKind = .task,
        management: ProjectManagementMeta? = nil
    ) {
        let normalized = Self.normalizePath(projectPath)
        let components = normalized.split(separator: "/").map(String.init)
        let inferredSlug = slug ?? components.last ?? ""
        let inferredParent: String?
        if let parentPath {
            inferredParent = parentPath.isEmpty ? nil : Self.normalizePath(parentPath)
        } else if components.count > 2 {
            inferredParent = components.dropLast().joined(separator: "/")
        } else {
            inferredParent = nil
        }
        let inferredDepth = depth ?? max(0, components.count - 2)
        self.projectPath = normalized
        self.parentPath = inferredParent
        self.depth = inferredDepth
        self.slug = inferredSlug
        self.title = title ?? inferredSlug
        self.status = status
        self.orderKey = orderKey
        self.icon = icon
        self.customColumns = customColumns
        self.bodyMarkdown = bodyMarkdown
        self.hasMetaFile = hasMetaFile
        self.metaMtime = metaMtime
        self.frontmatter = frontmatter
        self.lineEnding = lineEnding
        self.rawFrontmatter = rawFrontmatter
        self.projectID = projectID
        self.parentProjectID = parentProjectID
        self.mountID = mountID
        self.recordKind = recordKind
        self.management = (management?.isEmpty == true) ? nil : management
    }

    private enum CodingKeys: String, CodingKey {
        case projectPath, parentPath, depth, slug, title, status, orderKey, icon
        case customColumns, bodyMarkdown, hasMetaFile, metaMtime, frontmatter
        case lineEnding, rawFrontmatter, projectID, parentProjectID, mountID, recordKind
        case management
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.projectPath = try c.decode(String.self, forKey: .projectPath)
        self.parentPath = try c.decodeIfPresent(String.self, forKey: .parentPath)
        self.depth = try c.decode(Int.self, forKey: .depth)
        self.slug = try c.decode(String.self, forKey: .slug)
        self.title = try c.decode(String.self, forKey: .title)
        self.status = try c.decode(String.self, forKey: .status)
        self.orderKey = try c.decode(String.self, forKey: .orderKey)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon)
        self.customColumns = try c.decodeIfPresent([String].self, forKey: .customColumns) ?? []
        self.bodyMarkdown = try c.decodeIfPresent(String.self, forKey: .bodyMarkdown) ?? ""
        self.hasMetaFile = try c.decodeIfPresent(Bool.self, forKey: .hasMetaFile) ?? false
        self.metaMtime = try c.decodeIfPresent(Double.self, forKey: .metaMtime) ?? 0
        self.frontmatter = try c.decodeIfPresent([String: String].self, forKey: .frontmatter) ?? [:]
        self.lineEnding = try c.decodeIfPresent(LineEnding.self, forKey: .lineEnding) ?? .lf
        self.rawFrontmatter = try c.decodeIfPresent(String.self, forKey: .rawFrontmatter) ?? ""
        self.projectID = try c.decodeIfPresent(String.self, forKey: .projectID)
        self.parentProjectID = try c.decodeIfPresent(String.self, forKey: .parentProjectID)
        self.mountID = try c.decodeIfPresent(String.self, forKey: .mountID)
        self.recordKind = try c.decodeIfPresent(FocalRecordKind.self, forKey: .recordKind) ?? .task
        let decodedMgmt = try c.decodeIfPresent(ProjectManagementMeta.self, forKey: .management)
        self.management = (decodedMgmt?.isEmpty == true) ? nil : decodedMgmt
    }

    public var area: String {
        let parts = projectPath.split(separator: "/").map(String.init)
        if parts.first == "areas", parts.count >= 2 { return parts[1] }
        return parts.first ?? ""
    }

    public var metaFilePath: String {
        projectPath.isEmpty ? "_project.md" : "\(projectPath)/_project.md"
    }

    public func toProjectHeader() -> ProjectHeader {
        ProjectHeader(
            area: area,
            slug: slug,
            relativePath: hasMetaFile ? metaFilePath : projectPath,
            title: title,
            frontmatter: frontmatter,
            lineEnding: lineEnding,
            rawFrontmatter: rawFrontmatter
        )
    }

    public static func normalizePath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/_project.md") {
            path = String(path.dropLast("/_project.md".count))
        } else if path == "_project.md" {
            path = ""
        }
        return path
    }
}

public extension ProjectHeader {
    /// Converts a legacy single-file `ProjectHeader` into a Path C hierarchical `ProjectNode`.
    func toProjectNode() -> ProjectNode {
        var base = relativePath
        if base.hasSuffix(".md") && !base.hasSuffix("/_project.md") {
            base = String(base.dropLast(3))
        }
        return ProjectNode(
            projectPath: base,
            slug: slug,
            title: title,
            status: frontmatter["status"] ?? "active",
            orderKey: frontmatter["order"] ?? "a0",
            icon: frontmatter["icon"],
            hasMetaFile: true,
            frontmatter: frontmatter,
            lineEnding: lineEnding,
            rawFrontmatter: rawFrontmatter
        )
    }
}
