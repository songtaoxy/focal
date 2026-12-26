#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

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

    static func defaultWidth(for columnID: ColumnID) -> Double {
        switch columnID {
        case FocalMTableColumns.status: return 84
        case FocalMTableColumns.title: return 280
        case FocalMTableColumns.uid: return 176
        case FocalMTableColumns.kind: return 86
        case FocalMTableColumns.parentID: return 132
        case FocalMTableColumns.projectRef: return 140
        case FocalMTableColumns.priority: return 82
        case FocalMTableColumns.progress: return 96
        case FocalMTableColumns.weight: return 74
        case FocalMTableColumns.start, FocalMTableColumns.due, FocalMTableColumns.sched: return 108
        case FocalMTableColumns.doneAt: return 148
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin: return 88
        case FocalMTableColumns.sourceMD, FocalMTableColumns.artifactPath: return 220
        case FocalMTableColumns.phone: return 126
        case FocalMTableColumns.email: return 176
        case FocalMTableColumns.geo: return 148
        case FocalMTableColumns.isPrivate: return 68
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
