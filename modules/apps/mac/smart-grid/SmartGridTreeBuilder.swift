#if os(macOS)
import FocalCore
import Foundation

/// Builds arbitrary-depth cycle-safe task item forests for `SmartGridDataSource`.
@MainActor
enum SmartGridTreeBuilder {
    static func buildForest(
        nodes: [TaskNode],
        groupID: String?,
        existingCache: [AnchorID: SmartGridTaskItem],
        nextCache: inout [AnchorID: SmartGridTaskItem],
        dirtyTasks: inout [AnchorID]
    ) -> (roots: [SmartGridTaskItem], structureChanged: Bool) {
        let presentIDs = Set(nodes.map(\.anchorID))
        var childrenMap: [AnchorID: [TaskNode]] = [:]
        var rootNodes: [TaskNode] = []

        for node in nodes {
            if let parentID = node.parentAnchorID,
               parentID != node.anchorID,
               presentIDs.contains(parentID) {
                childrenMap[parentID, default: []].append(node)
            } else {
                rootNodes.append(node)
            }
        }

        let orderedRoots = sortNodes(rootNodes)
        var visited = Set<AnchorID>()
        var structureChanged = false

        func materialize(_ node: TaskNode) -> SmartGridTaskItem {
            visited.insert(node.anchorID)
            let item: SmartGridTaskItem
            if let cached = existingCache[node.anchorID], cached.groupID == groupID {
                if cached.task != node {
                    cached.task = node
                    dirtyTasks.append(node.anchorID)
                }
                item = cached
            } else {
                structureChanged = true
                item = SmartGridTaskItem(anchorID: node.anchorID, groupID: groupID, task: node)
            }
            nextCache[node.anchorID] = item

            let oldChildIDs = item.children.map(\.anchorID)
            let childNodes = sortNodes(childrenMap[node.anchorID] ?? []).filter { !visited.contains($0.anchorID) }
            let nextChildren = childNodes.map(materialize(_:))
            if oldChildIDs != nextChildren.map(\.anchorID) {
                structureChanged = true
            }
            item.children = nextChildren
            return item
        }

        var roots = orderedRoots.filter { !visited.contains($0.anchorID) }.map(materialize(_:))
        // Recover any cycle members that were unreachable from roots.
        for node in sortNodes(nodes) where !visited.contains(node.anchorID) {
            roots.append(materialize(node))
            structureChanged = true
        }
        return (roots, structureChanged)
    }

    private static func sortNodes(_ nodes: [TaskNode]) -> [TaskNode] {
        nodes.sorted { lhs, rhs in
            let lo = lhs.fileExtras?.orderKey
            let ro = rhs.fileExtras?.orderKey
            if let lo, let ro, lo != ro {
                return lo < ro
            }
            return lhs.lineNumber < rhs.lineNumber
        }
    }
}
#endif
