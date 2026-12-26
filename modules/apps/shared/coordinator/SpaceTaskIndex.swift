import FocalCore
import Foundation

/// Pure in-memory derived task index replacing `FocalTaskStore` inside `SpaceSession`.
/// Zero `SQLite3` or `FocalTaskStore` dependencies; conforms directly to `TaskStorePort`.
public actor SpaceTaskIndex: TaskStorePort {
    struct StoredTask: Sendable {
        let node: TaskNode
        let recordKind: FocalRecordKind
        let mountID: String?
        let projectID: String?
        let parentProjectID: String?
        let filePath: String
        let bodyMarkdown: String
        let isArchived: Bool
        let fileMtime: Double
        let contentHash: String
        let sourceDocument: TaskFileDocument?
    }

    var tasksByAnchor: [AnchorID: StoredTask] = [:]
    var legacyDocAnchors: [String: [AnchorID]] = [:]
    var docHashesByPath: [String: String] = [:]
    var pathCAnchors: Set<AnchorID> = []
    var projectsByPath: [String: ProjectNode] = [:]
    var legacyProjectPaths: Set<String> = []
    var taskProjectPaths: Set<String> = []
    var negativeCache: NegativeMtimeCache = NegativeMtimeCache()

    public init() {}

    /// Releases transient hooks; pure in-memory index requires no handle teardown.
    public func close() async {}

    public func upsertDocument(_ document: ParsedDocument, fileMtime: Double, contentHash: String) async throws {
        removeLegacyDocument(projectPath: document.header.relativePath)
        var anchors: [AnchorID] = []
        anchors.reserveCapacity(document.tasks.count)
        for node in document.tasks {
            tasksByAnchor[node.anchorID] = StoredTask(
                node: node, recordKind: .task, mountID: nil, projectID: nil, parentProjectID: nil,
                filePath: "", bodyMarkdown: "", isArchived: false,
                fileMtime: fileMtime, contentHash: contentHash, sourceDocument: nil
            )
            anchors.append(node.anchorID)
            pathCAnchors.remove(node.anchorID)
        }
        legacyDocAnchors[document.header.relativePath] = anchors
        docHashesByPath[document.header.relativePath] = contentHash
        legacyProjectPaths.insert(document.header.relativePath)
        taskProjectPaths.insert(document.header.relativePath)
    }

    @discardableResult
    public func upsertDocumentIfChanged(
        _ document: ParsedDocument, fileMtime: Double, contentHash: String
    ) async throws -> Bool {
        if !contentHash.isEmpty, docHashesByPath[document.header.relativePath] == contentHash { return false }
        try await upsertDocument(document, fileMtime: fileMtime, contentHash: contentHash)
        return true
    }

    public func deleteDocument(projectPath: String) async throws {
        removeLegacyDocument(projectPath: projectPath)
    }

    @discardableResult
    public func syncPathCRepository(_ scan: PathCRepositoryScan) async throws -> Int {
        var nextProjects: [String: ProjectNode] = [:]
        var nextTaskProjectPaths = legacyProjectPaths
        for node in scan.projects {
            let normalized = ProjectNode.normalizePath(node.projectPath)
            guard !normalized.isEmpty else { continue }
            nextProjects[normalized] = node
            if node.recordKind == .task { nextTaskProjectPaths.insert(normalized) }
        }
        var changed = replacePathCTasks(
            documents: scan.taskFiles, mtimesByPath: scan.mtimesByPath,
            hashesByPath: scan.hashesByPath, useCompositeKey: false,
            taskProjectPaths: &nextTaskProjectPaths
        )
        if nextProjects != projectsByPath {
            changed += abs(nextProjects.count - projectsByPath.count)
        }
        projectsByPath = nextProjects
        taskProjectPaths = nextTaskProjectPaths
        return changed
    }

    @discardableResult
    public func syncVaultScan(
        vault _: VaultDescriptor, scan: VaultScanResult, hashesByPath: [String: String]
    ) async throws -> Int {
        var nextProjects: [String: ProjectNode] = [:]
        var nextTaskProjectPaths = legacyProjectPaths
        for entry in scan.projectTree {
            let node = entry.node
            let resolved = ProjectNode(
                projectPath: node.projectPath, parentPath: node.parentPath,
                depth: entry.resolvedDepth, slug: node.slug, title: node.title,
                status: node.status, orderKey: node.orderKey, icon: node.icon,
                customColumns: node.customColumns, bodyMarkdown: node.bodyMarkdown,
                hasMetaFile: node.hasMetaFile, metaMtime: node.metaMtime,
                frontmatter: node.frontmatter, lineEnding: node.lineEnding,
                rawFrontmatter: node.rawFrontmatter, projectID: node.projectID,
                parentProjectID: entry.resolvedParentID ?? node.parentProjectID,
                mountID: node.mountID, recordKind: node.recordKind
            )
            let key = ProjectNode.normalizePath(resolved.projectPath)
            if !key.isEmpty { nextProjects[key] = resolved }
            if resolved.recordKind == .task, !key.isEmpty { nextTaskProjectPaths.insert(key) }
        }
        let changed = replacePathCTasks(
            documents: scan.records, mtimesByPath: scan.mtimesByPath,
            hashesByPath: hashesByPath, useCompositeKey: true,
            taskProjectPaths: &nextTaskProjectPaths
        )
        projectsByPath = nextProjects
        taskProjectPaths = nextTaskProjectPaths
        negativeCache = scan.negativeCache
        return changed
    }

    public func loadNegativeCache() async throws -> NegativeMtimeCache { negativeCache }

    public func promoteClipToTask(
        _ document: TaskFileDocument, fileMtime: Double = 0, contentHash: String = ""
    ) async throws {
        let node = document.toTaskNode(treeDepth: 0, treePath: "/\(document.anchorID.rawValue)")
        tasksByAnchor[document.anchorID] = StoredTask(
            node: node, recordKind: .task, mountID: document.mountID,
            projectID: document.projectID, parentProjectID: document.parentProjectID,
            filePath: document.filePath, bodyMarkdown: document.bodyMarkdown,
            isArchived: document.isArchived, fileMtime: fileMtime,
            contentHash: contentHash, sourceDocument: document
        )
        pathCAnchors.insert(document.anchorID)
        let normPath = ProjectNode.normalizePath(document.projectPath)
        guard !normPath.isEmpty else { return }
        taskProjectPaths.insert(normPath)
        if projectsByPath[normPath] == nil, !normPath.lowercased().hasSuffix(".md") {
            projectsByPath[normPath] = ProjectNode(
                projectPath: normPath, projectID: document.projectID,
                parentProjectID: document.parentProjectID, mountID: document.mountID,
                recordKind: .task
            )
        }
    }

    public func fetchTask(anchorID: AnchorID) async throws -> TaskNode? {
        tasksByAnchor[anchorID]?.node
    }

    public func fetchTaskBodyMarkdown(anchorID: AnchorID) async throws -> String? {
        guard let row = tasksByAnchor[anchorID], !row.filePath.isEmpty else { return nil }
        return row.bodyMarkdown
    }

    public func fetchTaskFilePath(anchorID: AnchorID) async throws -> String? {
        guard let row = tasksByAnchor[anchorID], !row.filePath.isEmpty else { return nil }
        return row.filePath
    }

    public func fetchProjectsWithCounts(
        includePrivate: Bool
    ) async throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        let projects = projectsByPath.values
            .filter { !$0.projectPath.lowercased().hasSuffix(".md") }
            .sorted {
                if $0.depth != $1.depth { return $0.depth < $1.depth }
                if $0.orderKey != $1.orderKey { return $0.orderKey < $1.orderKey }
                return $0.title < $1.title
            }
        var counts: [String: Int] = [:]
        for row in tasksByAnchor.values where !row.isArchived && row.recordKind == .task {
            if !includePrivate && row.node.meta.isPrivate { continue }
            counts[row.node.projectPath, default: 0] += 1
        }
        return (projects, counts)
    }

    private func removeLegacyDocument(projectPath: String) {
        if let anchors = legacyDocAnchors.removeValue(forKey: projectPath) {
            for anchorID in anchors { tasksByAnchor.removeValue(forKey: anchorID) }
        }
        docHashesByPath.removeValue(forKey: projectPath)
        legacyProjectPaths.remove(projectPath)
        if !projectsByPath.keys.contains(projectPath) { taskProjectPaths.remove(projectPath) }
    }

    private func replacePathCTasks(
        documents: [TaskFileDocument],
        mtimesByPath: [String: Double],
        hashesByPath: [String: String],
        useCompositeKey: Bool,
        taskProjectPaths: inout Set<String>
    ) -> Int {
        let previousAnchors = pathCAnchors
        var nextAnchors = Set<AnchorID>()
        nextAnchors.reserveCapacity(documents.count)
        var changed = 0
        for doc in documents {
            let key = useCompositeKey ? "\(doc.mountID ?? "")::\(doc.filePath)" : doc.filePath
            let mtime = mtimesByPath[key] ?? mtimesByPath[doc.filePath] ?? 0
            let hash = hashesByPath[key] ?? hashesByPath[doc.filePath] ?? ""
            let existing = tasksByAnchor[doc.anchorID]
            let isDifferent = existing == nil
                || existing?.filePath != doc.filePath
                || existing?.recordKind != doc.recordKind
                || (!hash.isEmpty && existing?.contentHash != hash)
                || (hash.isEmpty && existing?.fileMtime != mtime)
            if isDifferent { changed += 1 }
            let node = doc.toTaskNode(treeDepth: 0, treePath: "/\(doc.anchorID.rawValue)")
            tasksByAnchor[doc.anchorID] = StoredTask(
                node: node, recordKind: doc.recordKind, mountID: doc.mountID,
                projectID: doc.projectID, parentProjectID: doc.parentProjectID,
                filePath: doc.filePath, bodyMarkdown: doc.bodyMarkdown,
                isArchived: doc.isArchived, fileMtime: mtime,
                contentHash: hash, sourceDocument: doc
            )
            nextAnchors.insert(doc.anchorID)
            if doc.recordKind == .task {
                let normPath = ProjectNode.normalizePath(doc.projectPath)
                if !normPath.isEmpty { taskProjectPaths.insert(normPath) }
            }
        }
        for staleID in previousAnchors where !nextAnchors.contains(staleID) {
            tasksByAnchor.removeValue(forKey: staleID)
            changed += 1
        }
        pathCAnchors = nextAnchors
        return changed
    }
}
