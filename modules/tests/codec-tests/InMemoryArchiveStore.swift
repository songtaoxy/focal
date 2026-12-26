import Foundation
@testable import FocalCore

actor InMemoryArchiveStore: TaskStorePort {
    private var docs: [String: [TaskNode]] = [:]
    private var tasks: [AnchorID: TaskNode] = [:]

    func upsertDocument(_ document: ParsedDocument, fileMtime: Double, contentHash: String) async throws {
        let path = document.header.relativePath
        if let old = docs.removeValue(forKey: path) {
            for task in old { tasks.removeValue(forKey: task.anchorID) }
        }
        docs[path] = document.tasks
        for task in document.tasks { tasks[task.anchorID] = task }
    }

    func deleteDocument(projectPath: String) async throws {
        if let old = docs.removeValue(forKey: projectPath) {
            for task in old { tasks.removeValue(forKey: task.anchorID) }
        }
    }

    func queryGrid(filter: TaskFilter, groupBy: TaskGroupKey, sortBy: TaskSortKey) async throws -> TaskGridSnapshot {
        let items = Array(tasks.values)
        let rollup = TaskGroupRollup(
            groupLabel: "All",
            totalCount: items.count,
            leafCount: items.count,
            doneLeafCount: 0,
            estimatedMinutesSum: 0,
            actualMinutesSum: 0
        )
        return TaskGridSnapshot(tasks: items, groups: [], totalRollup: rollup)
    }

    func searchFTS(query: String, limit: Int) async throws -> [TaskNode] {
        let q = query.lowercased()
        return Array(tasks.values.filter { $0.title.lowercased().contains(q) }.prefix(limit))
    }

    func fetchTask(anchorID: AnchorID) async throws -> TaskNode? {
        tasks[anchorID]
    }
}
