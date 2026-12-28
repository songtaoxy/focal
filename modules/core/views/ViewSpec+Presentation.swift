import Foundation

/// Presentation metadata (localized display title, SF Symbol, rule tooltip) for `ViewSpec` presets
/// without mutating underlying `views/*.json` schema identifiers or custom user-defined titles.
public extension ViewSpec {
    private static let builtInDisplayTitles: [String: (defaultEnglish: String, localized: String)] = [
        "all-tasks": ("All Tasks", "全部任务"),
        "today-focus": ("Today Focus", "今日聚焦"),
        "inbox-triage": ("Inbox Triage", "收件箱分拣"),
        "blocked-radar": ("Blocked Radar", "阻塞雷达"),
        "weekly-done": ("Weekly Done", "本周已完成"),
    ]

    /// Localized title for built-in presets while preserving custom titles in `views/*.json`.
    var displayTitle: String {
        if let entry = Self.builtInDisplayTitles[id] {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.caseInsensitiveCompare(entry.defaultEnglish) == .orderedSame || trimmed.isEmpty {
                return entry.localized
            }
        }
        return title
    }

    /// SF Symbol name representing each built-in preset inside sidebars and empty-state buttons.
    var iconName: String {
        switch id {
        case "all-tasks": return "tray.full"
        case "today-focus": return "sun.max"
        case "inbox-triage": return "tray"
        case "blocked-radar": return "exclamationmark.octagon"
        case "weekly-done": return "checkmark.circle"
        default: return "line.3.horizontal.decrease.circle"
        }
    }

    /// Human-readable filter/grouping/sort summary used for Hover tooltips.
    var ruleSummary: String {
        var parts: [String] = []
        if let statuses = filter.statuses, !statuses.isEmpty {
            let names = statuses.map { statusDisplayName($0) }.joined(separator: " / ")
            parts.append("状态：\(names)")
        } else {
            parts.append("状态：全部")
        }
        if let priorities = filter.priorities, !priorities.isEmpty {
            parts.append("优先级：\(priorities.map { $0.rawValue.uppercased() }.joined(separator: " / "))")
        }
        if let prefix = filter.projectPathPrefix?.trimmingCharacters(in: .whitespacesAndNewlines), !prefix.isEmpty {
            parts.append("路径：\(prefix)/")
        }
        if let tags = filter.tags, !tags.isEmpty {
            parts.append("标签：\(tags.map { "#\($0)" }.joined(separator: " "))")
        }
        if !filter.includePrivate {
            parts.append("排除 #private")
        }
        parts.append("分组：\(groupByDisplayName(groupBy))")
        parts.append("排序：\(sortByDisplayName(sortBy))")
        return parts.joined(separator: " · ")
    }

    private func statusDisplayName(_ status: TaskStatus) -> String {
        switch status {
        case .todo: return "待办"
        case .doing: return "进行中"
        case .blocked: return "阻塞"
        case .done: return "已完成"
        case .canceled: return "已取消"
        }
    }

    private func groupByDisplayName(_ group: ViewGroupSpec) -> String {
        switch group {
        case .none: return "不分组"
        case .status: return "状态"
        case .priority: return "优先级"
        case .project: return "项目"
        case .section: return "分节"
        case .custom(let col): return col
        }
    }

    private func sortByDisplayName(_ sort: TaskSortKey) -> String {
        switch sort {
        case .lineOrder: return "默认顺序"
        case .priority: return "优先级"
        case .due: return "截止日期"
        case .status: return "状态"
        case .title: return "标题"
        }
    }
}
