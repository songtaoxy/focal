#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

/// Bottom sheet sub-tab inside the desktop MTable workspace (`任务` / `通讯录`).
enum FocalMacSheetTab: String, CaseIterable, Identifiable, Sendable {
    case tasks
    case contacts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: return "任务"
        case .contacts: return "通讯录"
        }
    }

    var iconName: String {
        switch self {
        case .tasks: return "checklist"
        case .contacts: return "person.2"
        }
    }
}

/// Navigation target recording the originating task row/cell before jumping to `通讯录`.
struct FocalTaskReturnTarget: Identifiable, Equatable, Sendable {
    let table: String
    let mode: FocalMacComplexityMode
    let rowID: RowID
    let columnID: ColumnID?
    let taskTitle: String

    init(
        table: String = FocalMTableIdentifiers.primaryTableID,
        mode: FocalMacComplexityMode,
        rowID: RowID,
        columnID: ColumnID? = nil,
        taskTitle: String
    ) {
        self.table = table
        self.mode = mode
        self.rowID = rowID
        self.columnID = columnID
        let trimmed = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.taskTitle = trimmed.isEmpty ? rowID.rawValue : trimmed
    }

    var id: String {
        "\(table)|\(mode.rawValue)|\(rowID.rawValue)|\(columnID?.rawValue ?? "")"
    }
}

/// One-shot reveal directive instructing `FocalMacTableHostView` to center and select a target cell.
struct FocalPendingRevealTarget: Equatable, Sendable {
    let tab: FocalMacSheetTab
    let rowID: RowID
    let columnID: ColumnID?
    let token: UInt64
}

/// Dual complexity mode mapped directly to `focal.mtable` preset `ViewID`s.
enum FocalMacComplexityMode: String, CaseIterable, Identifiable, Sendable {
    case lightList
    case projectEng

    var id: String { rawValue }

    var viewID: ViewID {
        switch self {
        case .lightList: return FocalMTableIdentifiers.lightListViewID
        case .projectEng: return FocalMTableIdentifiers.projectEngineeringViewID
        }
    }

    var title: String {
        switch self {
        case .lightList: return "轻量清单"
        case .projectEng: return "项目工程"
        }
    }

    var iconName: String {
        switch self {
        case .lightList: return "checklist"
        case .projectEng: return "tablecells"
        }
    }

    var visibleColumnIDs: [ColumnID] {
        switch self {
        case .lightList: return FocalMTableColumns.lightListOrder
        case .projectEng: return FocalMTableColumns.projectEngineeringOrder
        }
    }

    var frozenColumnCount: Int {
        switch self {
        case .lightList: return 2
        case .projectEng: return 3
        }
    }

    var visibleColumns: [ColumnDefinition] {
        let lookup = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
        return visibleColumnIDs.compactMap { lookup[$0] }
    }

    static let minColumnWidth: Double = 56
    static let maxColumnWidth: Double = 800

    static func columnWidthsDefaultsKey(for mode: FocalMacComplexityMode) -> String {
        "focal.mac.mtable.columnWidths.\(mode.rawValue)"
    }

    static func clampColumnWidth(_ width: Double) -> Double {
        guard width.isFinite else { return minColumnWidth }
        return min(maxColumnWidth, max(minColumnWidth, width))
    }

    static func loadCustomColumnWidths(
        for mode: FocalMacComplexityMode,
        defaults: UserDefaults = .standard
    ) -> [ColumnID: Double] {
        guard let stored = defaults.dictionary(forKey: columnWidthsDefaultsKey(for: mode)) as? [String: Double] else {
            return [:]
        }
        var result: [ColumnID: Double] = [:]
        for (rawID, width) in stored where width.isFinite {
            result[ColumnID(rawID)] = clampColumnWidth(width)
        }
        return result
    }

    static func saveCustomColumnWidths(
        _ widths: [ColumnID: Double],
        for mode: FocalMacComplexityMode,
        defaults: UserDefaults = .standard
    ) {
        let key = columnWidthsDefaultsKey(for: mode)
        if widths.isEmpty {
            defaults.removeObject(forKey: key)
            return
        }
        var payload: [String: Double] = [:]
        for (colID, width) in widths where width.isFinite {
            payload[colID.rawValue] = clampColumnWidth(width)
        }
        defaults.set(payload, forKey: key)
    }

    static func resolvedWidth(
        for columnID: ColumnID,
        customWidths: [ColumnID: Double]
    ) -> Double {
        if let custom = customWidths[columnID], custom.isFinite {
            return clampColumnWidth(custom)
        }
        return defaultWidth(for: columnID)
    }

    static func defaultWidth(for columnID: ColumnID) -> Double {
        switch columnID {
        case FocalMTableColumns.uid: return 176
        case FocalMTableColumns.code: return 104
        case FocalMTableColumns.kind: return 86
        case FocalMTableColumns.taskType: return 92
        case FocalMTableColumns.subtype: return 96
        case FocalMTableColumns.title: return 280
        case FocalMTableColumns.parentID: return 132
        case FocalMTableColumns.projectRef: return 140
        case FocalMTableColumns.milestone: return 128
        case FocalMTableColumns.section: return 116
        case FocalMTableColumns.status: return 84
        case FocalMTableColumns.priority: return 82
        case FocalMTableColumns.progress: return 96
        case FocalMTableColumns.progressMode: return 88
        case FocalMTableColumns.weight: return 74
        case FocalMTableColumns.owner: return 96
        case FocalMTableColumns.members: return 156
        case FocalMTableColumns.reporter: return 96
        case FocalMTableColumns.reviewer: return 96
        case FocalMTableColumns.watchers: return 148
        case FocalMTableColumns.start, FocalMTableColumns.due, FocalMTableColumns.sched: return 108
        case FocalMTableColumns.actualStart, FocalMTableColumns.doneAt: return 148
        case FocalMTableColumns.remind: return 132
        case FocalMTableColumns.rec: return 116
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin, FocalMTableColumns.remMin: return 88
        case FocalMTableColumns.summary: return 240
        case FocalMTableColumns.remark: return 220
        case FocalMTableColumns.tags: return 152
        case FocalMTableColumns.dependsOn: return 164
        case FocalMTableColumns.risk: return 88
        case FocalMTableColumns.blockedReason: return 180
        case FocalMTableColumns.source: return 86
        case FocalMTableColumns.externalRef: return 156
        case FocalMTableColumns.sourceMD, FocalMTableColumns.artifactPath: return 220
        case FocalMTableColumns.phone: return 126
        case FocalMTableColumns.email: return 176
        case FocalMTableColumns.geo: return 148
        case FocalMTableColumns.isPrivate: return 68
        case FocalMTableColumns.contactUID: return 156
        case FocalMTableColumns.contactName: return 132
        case FocalMTableColumns.contactHandle: return 120
        case FocalMTableColumns.contactRole: return 120
        case FocalMTableColumns.contactDept: return 128
        case FocalMTableColumns.contactPhone: return 132
        case FocalMTableColumns.contactEmail: return 188
        case FocalMTableColumns.contactStatus: return 84
        case FocalMTableColumns.contactRemark: return 220
        default: return 120
        }
    }
}

/// Aggregated weighted progress metrics across the current table projection.
struct FocalWeightedProgressSummary: Equatable, Sendable {
    var totalCount: Int = 0
    var doneCount: Int = 0
    var inProgressCount: Int = 0
    var blockedCount: Int = 0
    var collapsedCount: Int = 0
    var totalWeight: Double = 0
    var weightedProgress: Double = 0
}
#endif
