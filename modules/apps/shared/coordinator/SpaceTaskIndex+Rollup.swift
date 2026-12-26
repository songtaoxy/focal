import FocalCore
import Foundation

extension SpaceTaskIndex {
    static let emptyRollup = TaskGroupRollup(
        groupLabel: "all", totalCount: 0, leafCount: 0, doneLeafCount: 0,
        estimatedMinutesSum: 0, actualMinutesSum: 0
    )

    static func matches(row: StoredTask, filter: TaskFilter, tokens: [String]) -> Bool {
        guard row.recordKind == .task else { return false }
        let n = row.node
        if !filter.includePrivate && n.meta.isPrivate { return false }
        if let statuses = filter.statuses, !statuses.contains(n.status) { return false }
        if let priorities = filter.priorities {
            guard let pri = n.meta.priority, priorities.contains(pri) else { return false }
        }
        if let tags = filter.tags, !n.meta.tags.contains(where: { tags.contains($0) }) { return false }
        if let prefix = filter.projectPathPrefix {
            let norm = ProjectNode.normalizePath(prefix)
            if !norm.isEmpty {
                if norm.lowercased().hasSuffix(".md") {
                    if !n.projectPath.hasPrefix(norm) { return false }
                } else if n.projectPath != norm && !n.projectPath.hasPrefix(norm + "/") {
                    return false
                }
            }
        }
        return tokens.isEmpty || matchesTokens(row: row, tokens: tokens)
    }

    static func searchTokens(from raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func matchesTokens(row: StoredTask, tokens: [String]) -> Bool {
        let n = row.node
        let haystack = [
            n.anchorID.rawValue, n.title, n.section, n.projectPath,
            n.meta.tags.joined(separator: " "),
            n.meta.management?.owner ?? "",
            n.notes.joined(separator: " "),
            row.bodyMarkdown,
        ].joined(separator: " ").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    static func priorityRank(_ priority: Priority?) -> Int {
        switch priority {
        case .p0: 0
        case .p1: 1
        case .p2: 2
        case .p3: 3
        case nil: 4
        }
    }

    static func compareTasks(_ lhs: TaskNode, _ rhs: TaskNode, sortBy: TaskSortKey) -> Bool {
        switch sortBy {
        case .lineOrder:
            if lhs.projectPath != rhs.projectPath { return lhs.projectPath < rhs.projectPath }
            if lhs.lineNumber != rhs.lineNumber { return lhs.lineNumber < rhs.lineNumber }
            return lhs.title < rhs.title
        case .priority:
            let lr = priorityRank(lhs.meta.priority), rr = priorityRank(rhs.meta.priority)
            if lr != rr { return lr < rr }
            let ld = lhs.meta.due ?? "9999-99-99", rd = rhs.meta.due ?? "9999-99-99"
            if ld != rd { return ld < rd }
            return compareTasks(lhs, rhs, sortBy: .lineOrder)
        case .due:
            switch (lhs.meta.due, rhs.meta.due) {
            case let (ld?, rd?) where ld != rd: return ld < rd
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                let lr = priorityRank(lhs.meta.priority), rr = priorityRank(rhs.meta.priority)
                if lr != rr { return lr < rr }
                return lhs.lineNumber < rhs.lineNumber
            }
        case .status:
            if lhs.status.rawValue != rhs.status.rawValue { return lhs.status.rawValue < rhs.status.rawValue }
            let lr = priorityRank(lhs.meta.priority), rr = priorityRank(rhs.meta.priority)
            if lr != rr { return lr < rr }
            return compareTasks(lhs, rhs, sortBy: .lineOrder)
        case .title:
            let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return compareTasks(lhs, rhs, sortBy: .lineOrder)
        }
    }

    static func buildRollups(
        rows: [StoredTask], groupBy: TaskGroupKey, parentIDs: Set<AnchorID>
    ) -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        struct Acc {
            var total = 0, leaf = 0, doneLeaf = 0, est = 0, act = 0, activeLeaf = 0
            var progNum = 0.0, weightSum = 0.0
        }
        var totalAcc = Acc()
        var buckets: [String: Acc] = [:]
        for row in rows {
            let n = row.node
            let isLeaf = !parentIDs.contains(n.anchorID)
            let isDone = n.status == .done
            let est = isLeaf ? (n.meta.estimatedMinutes ?? 0) : 0
            let act = isLeaf ? (n.meta.actualMinutes ?? 0) : 0
            let active = isLeaf && n.status != .canceled
            let rawWeight = n.meta.management?.weight ?? 0
            let weight = rawWeight > 0 ? rawWeight : 1.0
            let progress: Double = isDone ? 100.0 : min(100.0, max(0.0, Double(n.meta.management?.progress ?? 0)))

            func apply(_ acc: inout Acc) {
                acc.total += 1
                guard isLeaf else { return }
                acc.leaf += 1
                if isDone { acc.doneLeaf += 1 }
                acc.est += est
                acc.act += act
                if active {
                    acc.activeLeaf += 1
                    acc.progNum += weight * progress
                    acc.weightSum += weight
                }
            }
            apply(&totalAcc)
            if groupBy != .none {
                let label = groupLabel(for: n, groupBy: groupBy)
                var bucket = buckets[label] ?? Acc()
                apply(&bucket)
                buckets[label] = bucket
            }
        }
        let total = TaskGroupRollup(
            groupLabel: "all", totalCount: totalAcc.total, leafCount: totalAcc.leaf,
            doneLeafCount: totalAcc.doneLeaf, estimatedMinutesSum: totalAcc.est,
            actualMinutesSum: totalAcc.act, activeLeafCount: totalAcc.activeLeaf,
            weightedProgressNumerator: totalAcc.progNum, weightedProgressWeightSum: totalAcc.weightSum
        )
        guard groupBy != .none else { return ([], total) }
        let groups = buckets.keys.sorted { lhs, rhs in
            if groupBy == .priority {
                return priorityRank(Priority(rawValue: lhs)) < priorityRank(Priority(rawValue: rhs))
            }
            return lhs < rhs
        }.compactMap { key -> TaskGroupRollup? in
            guard let acc = buckets[key] else { return nil }
            return TaskGroupRollup(
                groupLabel: key, totalCount: acc.total, leafCount: acc.leaf,
                doneLeafCount: acc.doneLeaf, estimatedMinutesSum: acc.est,
                actualMinutesSum: acc.act, activeLeafCount: acc.activeLeaf,
                weightedProgressNumerator: acc.progNum, weightedProgressWeightSum: acc.weightSum
            )
        }
        return (groups, total)
    }

    static func groupLabel(for node: TaskNode, groupBy: TaskGroupKey) -> String {
        switch groupBy {
        case .none: "all"
        case .status: node.status.rawValue
        case .priority: node.meta.priority?.rawValue ?? "(none)"
        case .project: node.projectPath
        case .section: node.section
        case .owner: node.meta.management?.owner.flatMap { $0.isEmpty ? nil : $0 } ?? "(none)"
        case .type: node.meta.management?.type?.rawValue ?? "task"
        case .milestone: node.meta.management?.milestone.flatMap { $0.isEmpty ? nil : $0 } ?? "(none)"
        case let .customColumn(key): node.meta.customColumns[key] ?? "(none)"
        }
    }

    static func buildPriorityBuckets(from groups: [TaskGroupRollup]) -> [PriorityDistributionBucket] {
        let lookup = Dictionary(uniqueKeysWithValues: groups.map { ($0.groupLabel, $0) })
        let ordered: [(Priority?, String)] = [
            (.p0, "p0"), (.p1, "p1"), (.p2, "p2"), (.p3, "p3"), (nil, "(none)"),
        ]
        return ordered.map { priority, label in
            let row = lookup[label]
            return PriorityDistributionBucket(
                priority: priority, label: label, totalCount: row?.totalCount ?? 0,
                leafCount: row?.leafCount ?? 0, doneLeafCount: row?.doneLeafCount ?? 0
            )
        }
    }

    static func resolveReferenceDate(_ raw: String?) -> String {
        if let raw, parseISODate(raw) != nil { return String(raw.prefix(10)) }
        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    static func parseISODate(_ raw: String) -> Date? {
        let parts = String(raw.prefix(10)).split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return cal.date(from: DateComponents(year: y, month: m, day: d))
    }

    static func trailingDates(endingAt refDate: String, count: Int) -> [String] {
        guard count > 0, let end = parseISODate(refDate) else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return (0..<count).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: end) else { return nil }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
        }
    }
}
