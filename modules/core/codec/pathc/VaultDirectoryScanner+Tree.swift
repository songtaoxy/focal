import Foundation

extension VaultDirectoryScanner {
    struct ProjectTreeBuildOutput {
        let tree: [ScannedProjectTreeNode]
        let nodesByID: [String: ProjectNode]
        let nodesByMountPath: [String: ProjectNode]
        let diagnostics: [String]
    }

    /// Resolves `root` pinning, explicit `parent_id` priority, physical ancestor fallback, and cycle breaking.
    static func buildProjectTree(from inputNodes: [ProjectNode]) -> ProjectTreeBuildOutput {
        let sorted = inputNodes.sorted {
            ($0.mountID ?? "", $0.projectPath, $0.projectID ?? "") <
                ($1.mountID ?? "", $1.projectPath, $1.projectID ?? "")
        }

        var nodesByID: [String: ProjectNode] = [:]
        var nodesByMountPath: [String: ProjectNode] = [:]
        var diagnostics: [String] = []
        var keyByIndex: [Int: String] = [:]

        for (idx, node) in sorted.enumerated() {
            let mountKey = "\(node.mountID ?? "")::\(node.projectPath)"
            nodesByMountPath[mountKey] = node
            let resolvedKey: String
            if let pid = node.projectID, !pid.isEmpty {
                if nodesByID[pid] != nil {
                    diagnostics.append("duplicate_project_id:\(pid):\(mountKey)")
                    resolvedKey = mountKey
                } else {
                    nodesByID[pid] = node
                    resolvedKey = pid
                }
            } else {
                resolvedKey = mountKey
            }
            keyByIndex[idx] = resolvedKey
        }

        var resolvedParentByKey: [String: String?] = [:]
        var forcedRootKeys = Set<String>()
        var cycleBrokenKeys = Set<String>()

        for (idx, node) in sorted.enumerated() {
            guard let key = keyByIndex[idx] else { continue }
            if node.projectID == rootProjectID {
                resolvedParentByKey[key] = nil
                forcedRootKeys.insert(key)
                continue
            }

            if let explicitParent = node.parentProjectID, !explicitParent.isEmpty {
                if explicitParent == node.projectID {
                    resolvedParentByKey[key] = nil
                    cycleBrokenKeys.insert(key)
                    diagnostics.append("project_self_cycle:\(key)")
                } else if nodesByID[explicitParent] != nil {
                    resolvedParentByKey[key] = explicitParent
                } else {
                    diagnostics.append("project_orphan_parent:\(key)->\(explicitParent)")
                    resolvedParentByKey[key] = nearestAncestorProjectID(
                        mountID: node.mountID ?? "",
                        directoryPath: node.projectPath,
                        includeSelf: false,
                        nodesByMountPath: nodesByMountPath
                    )
                }
            } else {
                resolvedParentByKey[key] = nearestAncestorProjectID(
                    mountID: node.mountID ?? "",
                    directoryPath: node.projectPath,
                    includeSelf: false,
                    nodesByMountPath: nodesByMountPath
                )
            }
        }

        // Break any remaining multi-node cycles deterministically.
        for (idx, _) in sorted.enumerated() {
            guard let startKey = keyByIndex[idx], !forcedRootKeys.contains(startKey) else { continue }
            var visited = Set<String>([startKey])
            var cursor = resolvedParentByKey[startKey] ?? nil
            while let current = cursor {
                if !visited.insert(current).inserted {
                    resolvedParentByKey[startKey] = nil
                    cycleBrokenKeys.insert(startKey)
                    diagnostics.append("project_cycle_broken:\(startKey)")
                    break
                }
                cursor = resolvedParentByKey[current] ?? nil
            }
        }

        func computeDepth(for key: String) -> Int {
            var depth = 0
            var cursor = resolvedParentByKey[key] ?? nil
            var seen = Set<String>([key])
            while let parent = cursor, seen.insert(parent).inserted {
                depth += 1
                cursor = resolvedParentByKey[parent] ?? nil
            }
            return depth
        }

        var tree: [ScannedProjectTreeNode] = []
        tree.reserveCapacity(sorted.count)
        for (idx, node) in sorted.enumerated() {
            guard let key = keyByIndex[idx] else { continue }
            let isRootForced = forcedRootKeys.contains(key)
            let parentID = isRootForced ? nil : (resolvedParentByKey[key] ?? nil)
            let depth = isRootForced ? 0 : computeDepth(for: key)
            tree.append(ScannedProjectTreeNode(
                node: node,
                resolvedParentID: parentID,
                resolvedDepth: depth,
                isRootForced: isRootForced,
                cycleBroken: cycleBrokenKeys.contains(key)
            ))
        }

        tree.sort { lhs, rhs in
            if lhs.isRootForced != rhs.isRootForced { return lhs.isRootForced }
            if lhs.resolvedDepth != rhs.resolvedDepth { return lhs.resolvedDepth < rhs.resolvedDepth }
            if lhs.node.orderKey != rhs.node.orderKey { return lhs.node.orderKey < rhs.node.orderKey }
            return (lhs.node.mountID ?? "", lhs.node.projectPath) < (rhs.node.mountID ?? "", rhs.node.projectPath)
        }

        return ProjectTreeBuildOutput(
            tree: tree,
            nodesByID: nodesByID,
            nodesByMountPath: nodesByMountPath,
            diagnostics: diagnostics
        )
    }

    static func attachProjectIDs(
        to records: [TaskFileDocument],
        nodesByID: [String: ProjectNode],
        nodesByMountPath: [String: ProjectNode]
    ) -> [TaskFileDocument] {
        records.map { doc in
            let resolvedProjectID: String?
            if let explicit = doc.parentProjectID, !explicit.isEmpty, nodesByID[explicit] != nil {
                resolvedProjectID = explicit
            } else {
                resolvedProjectID = nearestAncestorProjectID(
                    mountID: doc.mountID ?? "",
                    directoryPath: doc.projectPath,
                    includeSelf: true,
                    nodesByMountPath: nodesByMountPath
                )
            }
            return copyDocument(doc, mountID: doc.mountID, projectID: resolvedProjectID, kind: doc.recordKind)
        }
    }

    static func nearestAncestorProjectID(
        mountID: String,
        directoryPath: String,
        includeSelf: Bool,
        nodesByMountPath: [String: ProjectNode]
    ) -> String? {
        var components = ProjectNode.normalizePath(directoryPath)
            .split(separator: "/")
            .map(String.init)
        if !includeSelf {
            guard !components.isEmpty else { return nil }
            components.removeLast()
        }
        while true {
            let candidate = components.joined(separator: "/")
            if let node = nodesByMountPath["\(mountID)::\(candidate)"],
               let pid = node.projectID, !pid.isEmpty {
                return pid
            }
            if components.isEmpty { break }
            components.removeLast()
        }
        return nil
    }

    /// Resolves nearest owning mount archive path `<mount>/<archiveDir>/<monthKey>/<fileName>`.
    public static func resolveArchivePath(
        forFileAbsolutePath fileAbsolutePath: String,
        in vault: VaultDescriptor,
        monthKey: String,
        archiveDir: String = "archive"
    ) -> (mount: VaultFolderMount, archiveRelativePath: String, archiveAbsoluteURL: URL)? {
        let fileURL = URL(fileURLWithPath: fileAbsolutePath).resolvingSymlinksInPath().standardizedFileURL
        let filePath = fileURL.path
        var bestMatch: (mount: VaultFolderMount, mountPathLength: Int, mountURL: URL)?

        for mount in vault.mounts {
            let trimmed = mount.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let mountURL = URL(fileURLWithPath: trimmed, isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let mountPath = mountURL.path
            let prefix = mountPath.hasSuffix("/") ? mountPath : mountPath + "/"
            if filePath == mountPath || filePath.hasPrefix(prefix) {
                if let current = bestMatch {
                    if mountPath.count > current.mountPathLength {
                        bestMatch = (mount, mountPath.count, mountURL)
                    }
                } else {
                    bestMatch = (mount, mountPath.count, mountURL)
                }
            }
        }

        guard let matched = bestMatch else { return nil }
        let archiveRel = TaskTreeKeys.archivePath(
            archiveDir: archiveDir,
            month: monthKey,
            fileName: fileURL.lastPathComponent
        )
        let archiveURL = matched.mountURL.appendingPathComponent(archiveRel)
        return (matched.mount, archiveRel, archiveURL)
    }

    static func copyDocument(_ doc: TaskFileDocument, mountID: String?, projectID: String?, kind: FocalRecordKind) -> TaskFileDocument {
        TaskFileDocument(
            anchorID: doc.anchorID, filePath: doc.filePath, projectPath: doc.projectPath,
            parentAnchorID: doc.parentAnchorID, section: doc.section, orderKey: doc.orderKey,
            status: doc.status, title: doc.title, meta: doc.meta, bodyMarkdown: doc.bodyMarkdown,
            archivedFrom: doc.archivedFrom, created: doc.created, updated: doc.updated,
            lineEnding: doc.lineEnding, rawFrontmatter: doc.rawFrontmatter, extraFrontmatter: doc.extraFrontmatter,
            projectID: projectID, parentProjectID: doc.parentProjectID, mountID: mountID, recordKind: kind
        )
    }

    static func relativePath(of url: URL, from root: URL) -> String {
        let basePath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let fullPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        if fullPath == basePath { return "" }
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"
        return fullPath.hasPrefix(prefix) ? String(fullPath.dropFirst(prefix.count)) : url.lastPathComponent
    }

    static func writeAtomic(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp, options: [.atomic])
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) }
        else { try fm.moveItem(at: tmp, to: url) }
    }
}
