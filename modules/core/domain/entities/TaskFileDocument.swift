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
        extraFrontmatter: [String: String] = [:]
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
        newUpdated: String? = nil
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
