import Foundation

/// Immutable drilldown filter produced when clicking a metric, status, priority,
/// effort, or daily-trend item inside the workspace analytics overview.
public struct AnalyticsDrilldownFilter: Sendable, Equatable, Hashable, Codable {
    public enum Kind: Sendable, Equatable, Hashable, Codable {
        case allTasks
        case status(TaskStatus)
        case priority(Priority?)
        case overdueOrDueToday
        case overdue
        case dueToday
        case completedOn(String)
        case canceledToday
        case hasEffort
        case completedLeaves
    }

    public let kind: Kind
    /// Optional `YYYY-MM-DD` reference day carried from `WorkspaceAnalyticsReport.referenceDate`.
    public let referenceDate: String?

    public init(kind: Kind, referenceDate: String? = nil) {
        let normalizedRef = Self.normalizeDay(referenceDate)
        if case .completedOn(let day) = kind {
            let normalizedDay = Self.normalizeDay(day) ?? day.trimmingCharacters(in: .whitespacesAndNewlines)
            self.kind = .completedOn(normalizedDay)
            self.referenceDate = normalizedRef ?? Self.normalizeDay(normalizedDay)
        } else {
            self.kind = kind
            self.referenceDate = normalizedRef
        }
    }

    public static func allTasks(referenceDate: String? = nil) -> Self {
        Self(kind: .allTasks, referenceDate: referenceDate)
    }

    public static func status(_ status: TaskStatus, referenceDate: String? = nil) -> Self {
        Self(kind: .status(status), referenceDate: referenceDate)
    }

    public static func priority(_ priority: Priority?, referenceDate: String? = nil) -> Self {
        Self(kind: .priority(priority), referenceDate: referenceDate)
    }

    public static func overdueOrDueToday(referenceDate: String) -> Self {
        Self(kind: .overdueOrDueToday, referenceDate: referenceDate)
    }

    public static func overdue(referenceDate: String) -> Self {
        Self(kind: .overdue, referenceDate: referenceDate)
    }

    public static func dueToday(referenceDate: String) -> Self {
        Self(kind: .dueToday, referenceDate: referenceDate)
    }

    public static func completedOn(_ day: String, referenceDate: String? = nil) -> Self {
        Self(kind: .completedOn(day), referenceDate: referenceDate)
    }

    public static func canceledToday(referenceDate: String) -> Self {
        Self(kind: .canceledToday, referenceDate: referenceDate)
    }

    public static func hasEffort(referenceDate: String? = nil) -> Self {
        Self(kind: .hasEffort, referenceDate: referenceDate)
    }

    public static func completedLeaves(referenceDate: String? = nil) -> Self {
        Self(kind: .completedLeaves, referenceDate: referenceDate)
    }

    /// Stable identifier suitable for SwiftUI change keys and diagnostics.
    public var filterID: String {
        let refSuffix = referenceDate.map { "@\($0)" } ?? ""
        switch kind {
        case .allTasks: return "allTasks\(refSuffix)"
        case .status(let status): return "status:\(status.rawValue)\(refSuffix)"
        case .priority(let priority): return "priority:\(priority?.rawValue ?? "none")\(refSuffix)"
        case .overdueOrDueToday: return "overdueOrDueToday\(refSuffix)"
        case .overdue: return "overdue\(refSuffix)"
        case .dueToday: return "dueToday\(refSuffix)"
        case .completedOn(let day): return "completedOn:\(day)\(refSuffix)"
        case .canceledToday: return "canceledToday\(refSuffix)"
        case .hasEffort: return "hasEffort\(refSuffix)"
        case .completedLeaves: return "completedLeaves\(refSuffix)"
        }
    }

    /// Concise Simplified Chinese label displayed in the active drilldown capsule.
    public var displayLabel: String {
        switch kind {
        case .allTasks:
            return "全部任务"
        case .status(let status):
            switch status {
            case .todo: return "待办"
            case .doing: return "进行中"
            case .blocked: return "阻塞"
            case .done: return "已完成"
            case .canceled: return "已取消"
            }
        case .priority(let priority):
            guard let priority else { return "无优先级" }
            return "优先级 \(priority.rawValue.uppercased())"
        case .overdueOrDueToday:
            return "逾期或今日到期"
        case .overdue:
            return "已逾期"
        case .dueToday:
            return "今日到期"
        case .completedOn(let day):
            return "完成于 \(day)"
        case .canceledToday:
            return "当日取消"
        case .hasEffort:
            return "有工时记录"
        case .completedLeaves:
            return "已完成叶子"
        }
    }

    public var requiresLeafCheck: Bool {
        if case .completedLeaves = kind { return true }
        return false
    }

    /// Evaluates a `TaskNode` using the same date/status/effort semantics as `SpaceTaskIndex.queryAnalytics`.
    public func matches(task: TaskNode, isLeaf: Bool, fallbackReferenceDate: String? = nil) -> Bool {
        matches(
            status: task.status,
            priority: task.meta.priority,
            due: task.meta.due,
            done: task.meta.done,
            estimatedMinutes: task.meta.estimatedMinutes,
            actualMinutes: task.meta.actualMinutes,
            isLeaf: isLeaf,
            fallbackReferenceDate: fallbackReferenceDate
        )
    }

    /// Shared pure matcher for both `TaskNode` projections and raw MTable cell dictionaries.
    public func matches(
        status: TaskStatus,
        priority: Priority?,
        due: String?,
        done: String?,
        estimatedMinutes: Int?,
        actualMinutes: Int?,
        isLeaf: Bool,
        fallbackReferenceDate: String? = nil
    ) -> Bool {
        let refDay = referenceDate
            ?? Self.normalizeDay(fallbackReferenceDate)
            ?? Self.todayDayString()
        let isActiveStatus = (status == .todo || status == .doing || status == .blocked)

        switch kind {
        case .allTasks:
            return true
        case .status(let target):
            return status == target
        case .priority(let target):
            return priority == target
        case .overdueOrDueToday:
            guard isActiveStatus, let dueDay = Self.normalizeDay(due) else { return false }
            return dueDay <= refDay
        case .overdue:
            guard isActiveStatus, let dueDay = Self.normalizeDay(due) else { return false }
            return dueDay < refDay
        case .dueToday:
            guard isActiveStatus, let dueDay = Self.normalizeDay(due) else { return false }
            return dueDay == refDay
        case .completedOn(let targetDay):
            guard status == .done,
                  let normalizedTarget = Self.normalizeDay(targetDay),
                  let doneDay = Self.normalizeDay(done) else { return false }
            return doneDay == normalizedTarget
        case .canceledToday:
            guard status == .canceled, let doneDay = Self.normalizeDay(done) else { return false }
            return doneDay == refDay
        case .hasEffort:
            return (estimatedMinutes ?? 0) > 0 || (actualMinutes ?? 0) > 0
        case .completedLeaves:
            return status == .done && isLeaf
        }
    }

    /// Extracts a validated `YYYY-MM-DD` prefix from date or ISO timestamp text.
    public static func normalizeDay(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let prefix = String(trimmed.prefix(10))
        let bytes = Array(prefix.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        for idx in [0, 1, 2, 3, 5, 6, 8, 9] {
            guard bytes[idx] >= 48 && bytes[idx] <= 57 else { return nil }
        }
        return prefix
    }

    public static func todayDayString(date: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
