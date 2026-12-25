import Foundation

/// Immutable Path C single-task `.md` file entity (YAML Frontmatter + free Markdown body).
public struct TaskFileDocument: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: AnchorID { anchorID }

    public let anchorID: AnchorID
    public let filePath: String
    public let projectPath: String
    public let parentAnchorID: AnchorID?
    public let section: String
    public let orderKey: String
    public let status: TaskStatus
    public let title: String
    public let meta: InlineMeta
    public let bodyMarkdown: String
    public let archivedFrom: String?
    public let created: String?
    public let updated: String?
    public let lineEnding: LineEnding
    public let rawFrontmatter: String
    public let extraFrontmatter: [String: String]
    public let projectID: String?
    public let parentProjectID: String?
    public let mountID: String?
    public let recordKind: FocalRecordKind

    public init(
        anchorID: AnchorID,
        filePath: String,
        projectPath: String,
        parentAnchorID: AnchorID? = nil,
        section: String = "",
        orderKey: String = "1000",
        status: TaskStatus = .todo,
        title: String,
        meta: InlineMeta = .empty,
        bodyMarkdown: String = "",
        archivedFrom: String? = nil,
        created: String? = nil,
        updated: String? = nil,
        lineEnding: LineEnding = .lf,
        rawFrontmatter: String = "",
        extraFrontmatter: [String: String] = [:],
        projectID: String? = nil,
        parentProjectID: String? = nil,
        mountID: String? = nil,
        recordKind: FocalRecordKind = .task
    ) {
        self.anchorID = anchorID
        self.filePath = filePath
        self.projectPath = ProjectNode.normalizePath(projectPath)
        self.parentAnchorID = parentAnchorID
        self.section = section
        self.orderKey = orderKey
        self.status = status
        self.title = title
        self.meta = meta
        self.bodyMarkdown = bodyMarkdown
        self.archivedFrom = archivedFrom
        self.created = created
        self.updated = updated
        self.lineEnding = lineEnding
        self.rawFrontmatter = rawFrontmatter
        self.extraFrontmatter = extraFrontmatter
        self.projectID = projectID
        self.parentProjectID = parentProjectID
        self.mountID = mountID
        self.recordKind = recordKind
    }

    private enum CodingKeys: String, CodingKey {
        case anchorID, filePath, projectPath, parentAnchorID, section, orderKey, status, title
        case meta, bodyMarkdown, archivedFrom, created, updated, lineEnding, rawFrontmatter
        case extraFrontmatter, projectID, parentProjectID, mountID, recordKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.anchorID = try c.decode(AnchorID.self, forKey: .anchorID)
        self.filePath = try c.decode(String.self, forKey: .filePath)
        self.projectPath = try c.decode(String.self, forKey: .projectPath)
        self.parentAnchorID = try c.decodeIfPresent(AnchorID.self, forKey: .parentAnchorID)
        self.section = try c.decodeIfPresent(String.self, forKey: .section) ?? ""
        self.orderKey = try c.decodeIfPresent(String.self, forKey: .orderKey) ?? "1000"
        self.status = try c.decodeIfPresent(TaskStatus.self, forKey: .status) ?? .todo
        self.title = try c.decode(String.self, forKey: .title)
        self.meta = try c.decodeIfPresent(InlineMeta.self, forKey: .meta) ?? .empty
        self.bodyMarkdown = try c.decodeIfPresent(String.self, forKey: .bodyMarkdown) ?? ""
        self.archivedFrom = try c.decodeIfPresent(String.self, forKey: .archivedFrom)
        self.created = try c.decodeIfPresent(String.self, forKey: .created)
        self.updated = try c.decodeIfPresent(String.self, forKey: .updated)
        self.lineEnding = try c.decodeIfPresent(LineEnding.self, forKey: .lineEnding) ?? .lf
        self.rawFrontmatter = try c.decodeIfPresent(String.self, forKey: .rawFrontmatter) ?? ""
        self.extraFrontmatter = try c.decodeIfPresent([String: String].self, forKey: .extraFrontmatter) ?? [:]
        self.projectID = try c.decodeIfPresent(String.self, forKey: .projectID)
        self.parentProjectID = try c.decodeIfPresent(String.self, forKey: .parentProjectID)
        self.mountID = try c.decodeIfPresent(String.self, forKey: .mountID)
        self.recordKind = try c.decodeIfPresent(FocalRecordKind.self, forKey: .recordKind) ?? .task
    }

    public var isArchived: Bool {
        TaskTreeKeys.isArchivePath(filePath)
    }

    public var fileName: String {
        (filePath as NSString).lastPathComponent
    }

    /// Converts this standalone Path C file entity into a `TaskNode` snapshot for indexing and UI.
    public func toTaskNode(treeDepth: Int = 0, treePath: String? = nil) -> TaskNode {
        let resolvedTreePath = treePath ?? "/\(anchorID.rawValue)"
        let extras = TaskFileExtras(
            filePath: filePath,
            orderKey: orderKey,
            bodyMarkdown: bodyMarkdown,
            rootAnchorID: parentAnchorID == nil ? anchorID : nil,
            treeDepth: treeDepth,
            treePath: resolvedTreePath,
            archivedFrom: archivedFrom,
            isArchived: isArchived,
            created: created,
            updated: updated
        )
        let notes = bodyMarkdown.isEmpty ? [] : [bodyMarkdown]
        return TaskNode(
            anchorID: anchorID,
            projectPath: projectPath,
            section: section,
            lineNumber: 0,
            indentLevel: treeDepth,
            parentAnchorID: parentAnchorID,
            status: status,
            title: title,
            notes: notes,
            meta: meta,
            rawLine: "",
            fileExtras: extras
        )
    }
}

/// Optional Path C file-level attributes attached to `TaskNode` without bloating legacy hot layout.
public struct TaskFileExtras: Sendable, Equatable, Hashable, Codable {
    public let filePath: String
    public let orderKey: String
    public let bodyMarkdown: String
    public let rootAnchorID: AnchorID?
    public let treeDepth: Int
    public let treePath: String
    public let archivedFrom: String?
    public let isArchived: Bool
    public let created: String?
    public let updated: String?

    public init(
        filePath: String,
        orderKey: String = "1000",
        bodyMarkdown: String = "",
        rootAnchorID: AnchorID? = nil,
        treeDepth: Int = 0,
        treePath: String = "",
        archivedFrom: String? = nil,
        isArchived: Bool = false,
        created: String? = nil,
        updated: String? = nil
    ) {
        self.filePath = filePath
        self.orderKey = orderKey
        self.bodyMarkdown = bodyMarkdown
        self.rootAnchorID = rootAnchorID
        self.treeDepth = treeDepth
        self.treePath = treePath
        self.archivedFrom = archivedFrom
        self.isArchived = isArchived
        self.created = created
        self.updated = updated
    }
}

public extension TaskNode {
    var filePath: String { fileExtras?.filePath ?? projectPath }
    var orderKey: String { fileExtras?.orderKey ?? String(lineNumber) }
    var bodyMarkdown: String { fileExtras?.bodyMarkdown ?? notes.joined(separator: "\n") }
    var rootAnchorID: AnchorID? { fileExtras?.rootAnchorID }
    var treeDepth: Int { fileExtras?.treeDepth ?? indentLevel }
    var treePath: String { fileExtras?.treePath ?? "/\(anchorID.rawValue)" }
    var archivedFrom: String? { fileExtras?.archivedFrom }
    var isArchived: Bool { fileExtras?.isArchived ?? TaskTreeKeys.isArchivePath(projectPath) }
    var createdAt: String? { fileExtras?.created }
    var updatedAt: String? { fileExtras?.updated }

    func withFileExtras(_ extras: TaskFileExtras) -> TaskNode {
        TaskNode(
            anchorID: anchorID,
            lineNumber: lineNumber,
            indentLevel: extras.treeDepth,
            parentAnchorID: parentAnchorID,
            status: status,
            notes: notes,
            meta: meta,
            text: text,
            fileExtras: extras
        )
    }
}
