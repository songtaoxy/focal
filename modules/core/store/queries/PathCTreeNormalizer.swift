import Foundation

/// Diagnostics emitted during Path C tree normalization (cycle breaking / orphan recovery).
public struct PathCTreeDiagnostic: Sendable, Equatable {
    public let anchorID: AnchorID
    public let kind: String
    public let message: String

    public init(anchorID: AnchorID, kind: String, message: String) {
        self.anchorID = anchorID
        self.kind = kind
        self.message = message
    }
}

/// V3 vault routing and classification metadata carried alongside normalized Path C nodes.
public struct PathCRecordMetadata: Sendable, Equatable, Hashable {
    public let projectID: String?
    public let parentProjectID: String?
    public let mountID: String?
    public let recordKind: FocalRecordKind

    public init(
        projectID: String? = nil,
        parentProjectID: String? = nil,
        mountID: String? = nil,
        recordKind: FocalRecordKind = .task
    ) {
        self.projectID = projectID
        self.parentProjectID = parentProjectID
        self.mountID = mountID
        self.recordKind = recordKind
    }

    public static let defaultTask = PathCRecordMetadata()
}

/// Tree-ordered Path C projection and cycle-breaking/orphan-recovery engine.
public enum PathCTreeNormalizer {
    public struct NormalizedTree: Sendable {
        public let nodes: [TaskNode]
        public let diagnostics: [PathCTreeDiagnostic]
        public let leafIDs: Set<AnchorID>
        public let recordMetaByID: [AnchorID: PathCRecordMetadata]

        public init(
            nodes: [TaskNode],
            diagnostics: [PathCTreeDiagnostic],
            leafIDs: Set<AnchorID>,
            recordMetaByID: [AnchorID: PathCRecordMetadata] = [:]
        ) {
            self.nodes = nodes
            self.diagnostics = diagnostics
            self.leafIDs = leafIDs
            self.recordMetaByID = recordMetaByID
        }
    }

    /// Normalizes a flat set of `TaskFileDocument`s into cycle-free, depth-ordered `TaskNode`s.
    /// Clips stay flat and are excluded from `leafIDs` so they never pollute task completion rollups.
    public static func normalize(documents: [TaskFileDocument]) -> NormalizedTree {
        let taskDocs = documents.filter { $0.recordKind == .task }
        let clipDocs = documents.filter { $0.recordKind == .clip }
        let byID = Dictionary(uniqueKeysWithValues: taskDocs.map { ($0.anchorID, $0) })
        var effectiveParent: [AnchorID: AnchorID?] = [:]
        var diagnostics: [PathCTreeDiagnostic] = []
        var recordMetaByID: [AnchorID: PathCRecordMetadata] = [:]
        for doc in documents {
            recordMetaByID[doc.anchorID] = PathCRecordMetadata(
                projectID: doc.projectID,
                parentProjectID: doc.parentProjectID,
                mountID: doc.mountID,
                recordKind: doc.recordKind
            )
        }

        for doc in taskDocs {
            guard let p = doc.parentAnchorID else {
                effectiveParent[doc.anchorID] = .some(nil)
                continue
            }
            if p == doc.anchorID || byID[p] == nil {
                diagnostics.append(PathCTreeDiagnostic(
                    anchorID: doc.anchorID,
                    kind: p == doc.anchorID ? "self_cycle" : "orphan_parent",
                    message: "Detached invalid parent \(p.rawValue) -> promoted to project root"
                ))
                effectiveParent[doc.anchorID] = .some(nil)
            } else {
                effectiveParent[doc.anchorID] = .some(p)
            }
        }

        // Break multi-node cycles cleanly by promoting the cycle entry node to root.
        for doc in taskDocs {
            var seen: Set<AnchorID> = []
            var cur: AnchorID? = doc.anchorID
            while let id = cur {
                if !seen.insert(id).inserted {
                    diagnostics.append(PathCTreeDiagnostic(
                        anchorID: id,
                        kind: "cycle_broken",
                        message: "Detected parent cycle at \(id.rawValue); promoted to project root"
                    ))
                    effectiveParent[id] = .some(nil)
                    break
                }
                cur = effectiveParent[id] ?? nil
            }
        }

        var childrenByParent: [AnchorID: [TaskFileDocument]] = [:]
        var roots: [TaskFileDocument] = []
        for doc in taskDocs {
            if let p = effectiveParent[doc.anchorID] ?? nil {
                childrenByParent[p, default: []].append(doc)
            } else {
                roots.append(doc)
            }
        }
        let sortDocs: (TaskFileDocument, TaskFileDocument) -> Bool = { a, b in
            let na = Double(a.orderKey) ?? 0
            let nb = Double(b.orderKey) ?? 0
            if na != nb { return na < nb }
            return a.filePath < b.filePath
        }
        roots.sort(by: sortDocs)
        for k in childrenByParent.keys { childrenByParent[k]?.sort(by: sortDocs) }

        var result: [TaskNode] = []
        var leafIDs: Set<AnchorID> = []
        func visit(_ doc: TaskFileDocument, depth: Int, rootID: AnchorID, prefixPath: String) {
            let path = "\(prefixPath)/\(doc.anchorID.rawValue)"
            let kids = childrenByParent[doc.anchorID] ?? []
            if kids.isEmpty { leafIDs.insert(doc.anchorID) }
            let resolvedParent = effectiveParent[doc.anchorID] ?? nil
            let extras = TaskFileExtras(
                filePath: doc.filePath,
                orderKey: doc.orderKey,
                bodyMarkdown: doc.bodyMarkdown,
                rootAnchorID: rootID,
                treeDepth: depth,
                treePath: path,
                archivedFrom: doc.archivedFrom,
                isArchived: doc.isArchived,
                created: doc.created,
                updated: doc.updated
            )
            result.append(TaskNode(
                anchorID: doc.anchorID,
                projectPath: doc.projectPath,
                section: doc.section,
                lineNumber: result.count + 1,
                indentLevel: depth,
                parentAnchorID: resolvedParent,
                status: doc.status,
                title: doc.title,
                notes: doc.bodyMarkdown.isEmpty ? [] : [doc.bodyMarkdown],
                meta: doc.meta,
                rawLine: "",
                fileExtras: extras
            ))
            for child in kids {
                visit(child, depth: depth + 1, rootID: rootID, prefixPath: path)
            }
        }
        for root in roots {
            visit(root, depth: 0, rootID: root.anchorID, prefixPath: "")
        }
        for clip in clipDocs.sorted(by: sortDocs) {
            let extras = TaskFileExtras(
                filePath: clip.filePath,
                orderKey: clip.orderKey,
                bodyMarkdown: clip.bodyMarkdown,
                rootAnchorID: clip.anchorID,
                treeDepth: 0,
                treePath: "/clip/\(clip.anchorID.rawValue)",
                archivedFrom: clip.archivedFrom,
                isArchived: clip.isArchived,
                created: clip.created,
                updated: clip.updated
            )
            result.append(TaskNode(
                anchorID: clip.anchorID,
                projectPath: clip.projectPath,
                section: clip.section,
                lineNumber: result.count + 1,
                indentLevel: 0,
                parentAnchorID: nil,
                status: clip.status,
                title: clip.title,
                notes: clip.bodyMarkdown.isEmpty ? [] : [clip.bodyMarkdown],
                meta: clip.meta,
                rawLine: "",
                fileExtras: extras
            ))
        }
        return NormalizedTree(
            nodes: result,
            diagnostics: diagnostics,
            leafIDs: leafIDs,
            recordMetaByID: recordMetaByID
        )
    }

    /// Computes leaf-only rollup across a project path prefix, excluding clip records by default.
    public static func rollupSubtree(
        nodes: [TaskNode],
        leafIDs: Set<AnchorID>,
        projectPathPrefix: String,
        recordMetaByID: [AnchorID: PathCRecordMetadata] = [:]
    ) -> TaskGroupRollup {
        let prefix = ProjectNode.normalizePath(projectPathPrefix)
        let scoped = nodes.filter { node in
            if recordMetaByID[node.anchorID]?.recordKind == .clip { return false }
            if prefix.isEmpty { return true }
            return node.projectPath == prefix || node.projectPath.hasPrefix("\(prefix)/")
        }
        var leafCount = 0
        var doneLeaf = 0
        var est = 0
        var act = 0
        for node in scoped where leafIDs.contains(node.anchorID) {
            leafCount += 1
            if node.status == .done || node.status == .canceled { doneLeaf += 1 }
            est += node.meta.estimatedMinutes ?? 0
            act += node.meta.actualMinutes ?? 0
        }
        return TaskGroupRollup(
            groupLabel: prefix.isEmpty ? "all" : prefix,
            totalCount: scoped.count,
            leafCount: leafCount,
            doneLeafCount: doneLeaf,
            estimatedMinutesSum: est,
            actualMinutesSum: act
        )
    }
}
