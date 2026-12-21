import Foundation

/// Builds structured `SemanticTaskChange` records by comparing anchor-matched `TaskNode`s.
public enum TaskChangeSummaryBuilder {
    /// Returns every `WalFieldName` whose value differs between `before` and `after`.
    public static func changedFields(from before: TaskNode, to after: TaskNode) -> [WalFieldName] {
        var fields: [WalFieldName] = []
        if before.status != after.status { fields.append(.status) }
        if before.title != after.title { fields.append(.title) }
        if before.meta.priority != after.meta.priority { fields.append(.priority) }
        if before.meta.tags != after.meta.tags { fields.append(.tags) }
        if before.meta.due != after.meta.due { fields.append(.due) }
        if before.meta.scheduled != after.meta.scheduled { fields.append(.scheduled) }
        if before.meta.done != after.meta.done { fields.append(.done) }
        if before.meta.remind != after.meta.remind { fields.append(.remind) }
        if before.meta.estimatedMinutes != after.meta.estimatedMinutes { fields.append(.est) }
        if before.meta.actualMinutes != after.meta.actualMinutes { fields.append(.act) }
        if before.meta.recurrence != after.meta.recurrence { fields.append(.rec) }
        if before.meta.customColumns != after.meta.customColumns { fields.append(.customColumn) }
        if before.notes != after.notes { fields.append(.notes) }
        if before.section != after.section { fields.append(.section) }
        return fields
    }

    /// Formats a compact human-readable snapshot summary of a task for audit drawers.
    public static func formatSummary(_ task: TaskNode) -> String {
        var parts: [String] = [task.status.dslToken]
        if let prio = task.meta.priority {
            parts.append(prio.dslToken)
        }
        parts.append(task.title)
        if let due = task.meta.due {
            parts.append("due:\(due)")
        }
        if let done = task.meta.done {
            parts.append("done:\(done)")
        }
        return parts.joined(separator: " ")
    }

    public static func makeAdded(projectPath: String, after: TaskNode) -> SemanticTaskChange {
        SemanticTaskChange(
            anchorID: after.anchorID,
            projectPath: projectPath,
            kind: .added,
            changedFields: [],
            beforeSummary: nil,
            afterSummary: formatSummary(after)
        )
    }

    public static func makeRemoved(projectPath: String, before: TaskNode) -> SemanticTaskChange {
        SemanticTaskChange(
            anchorID: before.anchorID,
            projectPath: projectPath,
            kind: .removed,
            changedFields: [],
            beforeSummary: formatSummary(before),
            afterSummary: nil
        )
    }

    public static func makeModified(
        projectPath: String,
        before: TaskNode,
        after: TaskNode
    ) -> SemanticTaskChange? {
        let fields = changedFields(from: before, to: after)
        guard !fields.isEmpty else { return nil }
        return SemanticTaskChange(
            anchorID: after.anchorID,
            projectPath: projectPath,
            kind: .modified,
            changedFields: fields,
            beforeSummary: formatSummary(before),
            afterSummary: formatSummary(after)
        )
    }
}
