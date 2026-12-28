import FocalCore
import Foundation

/// Recursive project folder node used by macOS and iOS hierarchical sidebars.
public struct ProjectHierarchyNode: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let projectPath: String
    public let slug: String
    public let title: String
    public let orderKey: String
    public let taskCount: Int
    public let children: [ProjectHierarchyNode]?

    public init(
        projectPath: String,
        slug: String,
        title: String,
        orderKey: String = "a0",
        taskCount: Int,
        children: [ProjectHierarchyNode]?
    ) {
        self.id = projectPath
        self.projectPath = projectPath
        self.slug = slug
        self.title = title
        self.orderKey = orderKey
        self.taskCount = taskCount
        self.children = children
    }
}

public extension ProjectHierarchyBuilder {
    /// Recursively removes any project node whose normalized path matches `directoryPath` (case-insensitive).
    static func excluding(directoryPath: String, from nodes: [ProjectHierarchyNode]) -> [ProjectHierarchyNode] {
        let excluded = normalizeFolderPath(directoryPath).lowercased()
        guard !excluded.isEmpty else { return nodes }
        return nodes.compactMap { node in
            if normalizeFolderPath(node.projectPath).lowercased() == excluded {
                return nil
            }
            return ProjectHierarchyNode(
                projectPath: node.projectPath,
                slug: node.slug,
                title: node.title,
                orderKey: node.orderKey,
                taskCount: node.taskCount,
                children: node.children.map { excluding(directoryPath: excluded, from: $0) }
            )
        }
    }
}

/// Builds an arbitrary-depth project tree from Path C `ProjectNode` records and task paths.
public enum ProjectHierarchyBuilder {
    /// Returns true when `raw` points to a Markdown file path instead of a project directory.
    public static func isMarkdownFilePath(_ raw: String) -> Bool {
        ProjectNode.normalizePath(raw).lowercased().hasSuffix(".md")
    }

    /// Normalizes a project directory or markdown file path into its containing folder path.
    public static func normalizeFolderPath(_ raw: String) -> String {
        let path = ProjectNode.normalizePath(raw)
        if path.lowercased().hasSuffix(".md") {
            let parts = path.split(separator: "/").map(String.init)
            return parts.dropLast().joined(separator: "/")
        }
        return path
    }

    /// Returns true when `task` belongs to `prefix` or any nested descendant directory.
    public static func isTask(_ task: TaskNode, inProjectPath prefix: String) -> Bool {
        let normalizedPrefix = normalizeFolderPath(prefix)
        guard !normalizedPrefix.isEmpty else { return true }
        let taskPath = normalizeFolderPath(task.projectPath)
        return taskPath == normalizedPrefix || taskPath.hasPrefix(normalizedPrefix + "/")
    }

    /// Builds a deterministic recursive tree sorted by `orderKey` then `title`.
    public static func build(from projects: [ProjectNode], tasks: [TaskNode]) -> [ProjectHierarchyNode] {
        var counts: [String: Int] = [:]
        for task in tasks {
            let clean = normalizeFolderPath(task.projectPath)
            guard !clean.isEmpty else { continue }
            counts[clean, default: 0] += 1
        }
        return build(from: projects, taskCounts: counts)
    }

    /// Builds a deterministic recursive tree from indexed `ProjectNode` rows and per-path task counts.
    public static func build(from projects: [ProjectNode], taskCounts: [String: Int]) -> [ProjectHierarchyNode] {
        var metaByPath: [String: ProjectNode] = [:]
        var allPaths = Set<String>()
        var directCounts: [String: Int] = [:]

        for project in projects where !isMarkdownFilePath(project.projectPath) {
            let clean = normalizeFolderPath(project.projectPath)
            guard !clean.isEmpty else { continue }
            metaByPath[clean] = project
            insertAncestors(of: clean, into: &allPaths)
        }
        for (rawPath, count) in taskCounts where count > 0 {
            let clean = normalizeFolderPath(rawPath)
            guard !clean.isEmpty else { continue }
            directCounts[clean, default: 0] += count
            insertAncestors(of: clean, into: &allPaths)
        }

        var childrenByParent: [String: [String]] = [:]
        for path in allPaths {
            let parent = parentPath(of: path) ?? ""
            childrenByParent[parent, default: []].append(path)
        }

        func buildNode(path: String) -> ProjectHierarchyNode {
            let childPaths = (childrenByParent[path] ?? []).sorted { lhs, rhs in
                let lo = metaByPath[lhs]?.orderKey ?? "a0"
                let ro = metaByPath[rhs]?.orderKey ?? "a0"
                if lo != ro { return lo < ro }
                let lt = metaByPath[lhs]?.title ?? lastComponent(of: lhs)
                let rt = metaByPath[rhs]?.title ?? lastComponent(of: rhs)
                return lt.localizedStandardCompare(rt) == .orderedAscending
            }
            let builtChildren = childPaths.map(buildNode(path:))
            let totalCount = (directCounts[path] ?? 0) + builtChildren.reduce(0) { $0 + $1.taskCount }
            let meta = metaByPath[path]
            return ProjectHierarchyNode(
                projectPath: path,
                slug: meta?.slug ?? lastComponent(of: path),
                title: meta?.title ?? lastComponent(of: path),
                orderKey: meta?.orderKey ?? "a0",
                taskCount: totalCount,
                children: builtChildren.isEmpty ? nil : builtChildren
            )
        }

        let roots = (childrenByParent[""] ?? []).sorted { lhs, rhs in
            if lhs == "inbox" { return true }
            if rhs == "inbox" { return false }
            let lt = metaByPath[lhs]?.title ?? lastComponent(of: lhs)
            let rt = metaByPath[rhs]?.title ?? lastComponent(of: rhs)
            return lt.localizedStandardCompare(rt) == .orderedAscending
        }
        return roots.map(buildNode(path:))
    }

    private static func insertAncestors(of path: String, into set: inout Set<String>) {
        let parts = path.split(separator: "/").map(String.init)
        var current = ""
        for part in parts {
            current = current.isEmpty ? part : "\(current)/\(part)"
            set.insert(current)
        }
    }

    private static func parentPath(of path: String) -> String? {
        guard let idx = path.lastIndex(of: "/") else { return nil }
        return String(path[..<idx])
    }

    private static func lastComponent(of path: String) -> String {
        guard let idx = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: idx)...])
    }
}
