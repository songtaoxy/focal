#if os(macOS)
import AppKit
import FocalCore

/// Reference-identity group row item retained across incremental snapshot updates.
@MainActor
final class SmartGridGroupItem {
    let id: String
    var title: String
    var rollup: TaskGroupRollup?
    var tasks: [SmartGridTaskItem]

    init(id: String, title: String, rollup: TaskGroupRollup?, tasks: [SmartGridTaskItem]) {
        self.id = id
        self.title = title
        self.rollup = rollup
        self.tasks = tasks
    }
}

/// Reference-identity task row item wrapping an immutable `TaskNode`.
@MainActor
final class SmartGridTaskItem {
    let anchorID: AnchorID
    let groupID: String?
    var task: TaskNode

    init(anchorID: AnchorID, groupID: String?, task: TaskNode) {
        self.anchorID = anchorID
        self.groupID = groupID
        self.task = task
    }
}

/// Minimal change set computed when applying a new immutable `TaskGridSnapshot`.
struct SmartGridSnapshotDiff: Sendable {
    let structureChanged: Bool
    let dirtyGroupIDs: [String]
    let dirtyTaskAnchors: [AnchorID]
}

/// `NSOutlineViewDataSource` backed by contiguous `TaskNode` arrays and group buckets.
@MainActor
final class SmartGridDataSource: NSObject, NSOutlineViewDataSource {
    private(set) var groups: [SmartGridGroupItem] = []
    private(set) var flatTasks: [SmartGridTaskItem] = []
    private(set) var isGrouped: Bool = false

    private var groupCache: [String: SmartGridGroupItem] = [:]
    private var taskCache: [AnchorID: SmartGridTaskItem] = [:]
    private var lastGroupBy: ViewGroupSpec?

    /// Applies an immutable task array and optional precomputed snapshot rollups.
    func apply(
        tasks: [TaskNode],
        snapshot: TaskGridSnapshot?,
        groupBy: ViewGroupSpec,
        isSearchActive: Bool
    ) -> SmartGridSnapshotDiff {
        let effectiveGroupBy: ViewGroupSpec = isSearchActive ? .none : groupBy
        let nextIsGrouped = effectiveGroupBy != .none
        let modeChanged = (nextIsGrouped != isGrouped) || (effectiveGroupBy != lastGroupBy)

        var dirtyGroups: [String] = []
        var dirtyTasks: [AnchorID] = []
        var nextTaskCache: [AnchorID: SmartGridTaskItem] = [:]
        nextTaskCache.reserveCapacity(tasks.count)

        if !nextIsGrouped {
            let oldIDs = flatTasks.map(\.anchorID)
            var nextFlat: [SmartGridTaskItem] = []
            nextFlat.reserveCapacity(tasks.count)
            for node in tasks {
                let item: SmartGridTaskItem
                if let cached = taskCache[node.anchorID], cached.groupID == nil {
                    if cached.task != node {
                        cached.task = node
                        dirtyTasks.append(node.anchorID)
                    }
                    item = cached
                } else {
                    item = SmartGridTaskItem(anchorID: node.anchorID, groupID: nil, task: node)
                }
                nextTaskCache[node.anchorID] = item
                nextFlat.append(item)
            }
            let structureChanged = modeChanged || oldIDs != nextFlat.map(\.anchorID)
            flatTasks = nextFlat
            groups = []
            groupCache = [:]
            taskCache = nextTaskCache
            isGrouped = false
            lastGroupBy = effectiveGroupBy
            return SmartGridSnapshotDiff(
                structureChanged: structureChanged,
                dirtyGroupIDs: [],
                dirtyTaskAnchors: structureChanged ? [] : dirtyTasks
            )
        }

        let rollupLookup: [String: TaskGroupRollup] = {
            guard let snapshot else { return [:] }
            return Dictionary(uniqueKeysWithValues: snapshot.groups.map { ($0.groupLabel, $0) })
        }()

        var bucketOrder: [String] = []
        var bucketNodes: [String: [TaskNode]] = [:]
        for node in tasks {
            let key = Self.groupLabel(for: node, groupBy: effectiveGroupBy)
            if bucketNodes[key] == nil {
                bucketOrder.append(key)
                bucketNodes[key] = []
            }
            bucketNodes[key]?.append(node)
        }

        let oldGroupOrder = groups.map(\.id)
        var structureChanged = modeChanged || (oldGroupOrder != bucketOrder)
        var nextGroups: [SmartGridGroupItem] = []
        var nextGroupCache: [String: SmartGridGroupItem] = [:]
        nextGroups.reserveCapacity(bucketOrder.count)

        for key in bucketOrder {
            let nodes = bucketNodes[key] ?? []
            let rollup = rollupLookup[key] ?? Self.leafRollup(label: key, tasks: nodes)
            var childItems: [SmartGridTaskItem] = []
            childItems.reserveCapacity(nodes.count)

            for node in nodes {
                let item: SmartGridTaskItem
                if let cached = taskCache[node.anchorID], cached.groupID == key {
                    if cached.task != node {
                        cached.task = node
                        dirtyTasks.append(node.anchorID)
                    }
                    item = cached
                } else {
                    item = SmartGridTaskItem(anchorID: node.anchorID, groupID: key, task: node)
                }
                nextTaskCache[node.anchorID] = item
                childItems.append(item)
            }

            if let cachedGroup = groupCache[key] {
                let oldChildIDs = cachedGroup.tasks.map(\.anchorID)
                let newChildIDs = childItems.map(\.anchorID)
                if oldChildIDs != newChildIDs {
                    structureChanged = true
                }
                if cachedGroup.rollup != rollup {
                    dirtyGroups.append(key)
                }
                cachedGroup.rollup = rollup
                cachedGroup.tasks = childItems
                nextGroupCache[key] = cachedGroup
                nextGroups.append(cachedGroup)
            } else {
                structureChanged = true
                let newGroup = SmartGridGroupItem(id: key, title: key, rollup: rollup, tasks: childItems)
                nextGroupCache[key] = newGroup
                nextGroups.append(newGroup)
            }
        }

        groups = nextGroups
        flatTasks = []
        groupCache = nextGroupCache
        taskCache = nextTaskCache
        isGrouped = true
        lastGroupBy = effectiveGroupBy

        return SmartGridSnapshotDiff(
            structureChanged: structureChanged,
            dirtyGroupIDs: structureChanged ? [] : dirtyGroups,
            dirtyTaskAnchors: structureChanged ? [] : dirtyTasks
        )
    }

    func groupItem(id: String) -> SmartGridGroupItem? {
        groupCache[id]
    }

    func taskItem(anchorID: AnchorID) -> SmartGridTaskItem? {
        taskCache[anchorID]
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return isGrouped ? groups.count : flatTasks.count
        }
        if let group = item as? SmartGridGroupItem {
            return group.tasks.count
        }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return isGrouped ? groups[index] : flatTasks[index]
        }
        if let group = item as? SmartGridGroupItem {
            return group.tasks[index]
        }
        preconditionFailure("Task items have no outline children.")
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SmartGridGroupItem
    }

    // MARK: - Grouping & Fallback Leaf Rollup

    private static func groupLabel(for task: TaskNode, groupBy: ViewGroupSpec) -> String {
        switch groupBy {
        case .none: return "全部任务"
        case .status: return task.status.rawValue
        case .priority: return task.meta.priority?.dslToken ?? "未分级"
        case .project: return task.projectPath.isEmpty ? "默认项目" : task.projectPath
        case .section: return task.section.isEmpty ? "默认章节" : task.section
        case .custom(let column): return task.meta.customColumns[column] ?? "未设置"
        }
    }

    private static func leafRollup(label: String, tasks: [TaskNode]) -> TaskGroupRollup {
        let parentIDs = Set(tasks.compactMap(\.parentAnchorID))
        var leafCount = 0
        var doneLeafCount = 0
        var estSum = 0
        var actSum = 0
        for task in tasks where !parentIDs.contains(task.anchorID) {
            leafCount += 1
            if task.status == .done { doneLeafCount += 1 }
            estSum += task.meta.estimatedMinutes ?? 0
            actSum += task.meta.actualMinutes ?? 0
        }
        return TaskGroupRollup(
            groupLabel: label,
            totalCount: tasks.count,
            leafCount: leafCount,
            doneLeafCount: doneLeafCount,
            estimatedMinutesSum: estSum,
            actualMinutesSum: actSum
        )
    }
}
#endif
