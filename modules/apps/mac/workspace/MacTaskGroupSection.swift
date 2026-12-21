#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Grouped task bucket produced for `MacWorkspaceView` without blocking the main thread.
struct MacTaskGroupBucket: Identifiable, Sendable {
    let id: String
    let title: String
    let tasks: [TaskNode]

    static func build(from tasks: [TaskNode], groupBy: ViewGroupSpec) -> [MacTaskGroupBucket] {
        guard !tasks.isEmpty else { return [] }
        var order: [String] = []
        var buckets: [String: [TaskNode]] = [:]
        for task in tasks {
            let key = groupLabel(for: task, groupBy: groupBy)
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(task)
        }
        return order.map { key in
            MacTaskGroupBucket(id: key, title: key, tasks: buckets[key] ?? [])
        }
    }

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
}

/// Elevated `SurfaceCard` rendering a single grouped section of task rows.
struct MacTaskGroupSection: View {
    let bucket: MacTaskGroupBucket
    let highlightedAnchor: AnchorID?
    let onToggleStatus: (AnchorID, TaskStatus) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(bucket.title)
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Spacer()
                    BorderlessPill(
                        text: "\(bucket.tasks.count)",
                        tint: FocalColorPalette.secondaryText.color,
                        isMonospacedNumeric: true
                    )
                }
                ForEach(bucket.tasks) { task in
                    taskRow(task)
                }
            }
        }
    }

    private func taskRow(_ task: TaskNode) -> some View {
        let isHighlighted = highlightedAnchor == task.anchorID
        let isClosed = task.status == .done || task.status == .canceled
        return HStack(alignment: .center, spacing: 10) {
            TaskStatusGlyph(status: task.status, size: 17) { nextStatus in
                onToggleStatus(task.anchorID, nextStatus)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(FocalTypography.body)
                    .foregroundStyle(
                        isClosed
                            ? FocalColorPalette.tertiaryText.color
                            : FocalColorPalette.primaryText.color
                    )
                    .strikethrough(isClosed)
                Text("\(task.projectPath) · L\(task.lineNumber)")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                if let priority = task.meta.priority {
                    BorderlessPill.priority(priority)
                }
                if task.meta.isPrivate {
                    BorderlessPill.tag("#private")
                } else if let firstTag = task.meta.tags.first {
                    BorderlessPill.tag(firstTag)
                }
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isHighlighted
                        ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.12)
                        : Color.clear
                )
        )
    }
}
#endif
