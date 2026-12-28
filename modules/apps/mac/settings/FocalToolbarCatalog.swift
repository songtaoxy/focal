#if os(macOS)
import Combine
import Foundation

/// Logical categories organizing toolbar items inside the categorized "更多" popover.
enum FocalToolbarCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case searchFilter
    case viewLayout
    case dataStats
    case createEdit
    case workspaceSystem

    var id: String { rawValue }

    var title: String {
        switch self {
        case .searchFilter: return "搜索与筛选"
        case .viewLayout: return "视图与布局"
        case .dataStats: return "数据与统计"
        case .createEdit: return "新建与编辑"
        case .workspaceSystem: return "工作区与系统"
        }
    }

    var iconName: String {
        switch self {
        case .searchFilter: return "line.3.horizontal.decrease.circle"
        case .viewLayout: return "rectangle.3.group"
        case .dataStats: return "chart.bar"
        case .createEdit: return "square.and.pencil"
        case .workspaceSystem: return "gearshape"
        }
    }
}

/// Strongly-typed identifiers for every customizable item in Focal's single top toolbar.
enum FocalToolbarItemID: String, CaseIterable, Codable, Identifiable, Sendable {
    case search
    case filter
    case statusSort
    case modeSwitcher
    case views
    case group
    case tableStyle
    case columnWidth
    case focusMode
    case fields
    case stats
    case summary
    case export
    case baseline
    case quickTodo
    case newTask
    case syncMarkdown
    case undo
    case redo
    case reindex
    case workspaceStatus
    case settings
    case more
    case inspector

    var id: String { rawValue }

    var category: FocalToolbarCategory {
        switch self {
        case .search, .filter, .statusSort:
            return .searchFilter
        case .modeSwitcher, .views, .group, .tableStyle, .columnWidth, .focusMode:
            return .viewLayout
        case .fields, .stats, .summary, .export, .baseline:
            return .dataStats
        case .quickTodo, .newTask, .syncMarkdown, .undo, .redo:
            return .createEdit
        case .reindex, .workspaceStatus, .settings, .more, .inspector:
            return .workspaceSystem
        }
    }

    var title: String {
        switch self {
        case .search: return "搜索"
        case .filter: return "筛选"
        case .statusSort: return "排序状态"
        case .modeSwitcher: return "模式切换"
        case .views: return "视图"
        case .group: return "分组"
        case .tableStyle: return "风格"
        case .columnWidth: return "列宽"
        case .focusMode: return "专注"
        case .fields: return "字段"
        case .stats: return "统计"
        case .summary: return "汇总"
        case .export: return "导出"
        case .baseline: return "基线对比"
        case .quickTodo: return "轻量待办"
        case .newTask: return "新建任务"
        case .syncMarkdown: return "同步 .md"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .reindex: return "刷新索引"
        case .workspaceStatus: return "工作区状态"
        case .settings: return "设置"
        case .more: return "更多"
        case .inspector: return "记录详情"
        }
    }

    var iconName: String {
        switch self {
        case .search: return "magnifyingglass"
        case .filter: return "line.3.horizontal.decrease.circle"
        case .statusSort: return "arrow.up.arrow.down.circle"
        case .modeSwitcher: return "checklist"
        case .views: return "square.stack"
        case .group: return "rectangle.3.group"
        case .tableStyle: return "paintpalette"
        case .columnWidth: return "arrow.left.and.right.square"
        case .focusMode: return "arrow.up.left.and.arrow.down.right"
        case .fields: return "slider.horizontal.3"
        case .stats: return "chart.bar"
        case .summary: return "sum"
        case .export: return "square.and.arrow.up"
        case .baseline: return "clock.arrow.circlepath"
        case .quickTodo: return "plus.circle"
        case .newTask: return "plus"
        case .syncMarkdown: return "arrow.triangle.2.circlepath"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .reindex: return "arrow.clockwise"
        case .workspaceStatus: return "folder.badge.plus"
        case .settings: return "gearshape"
        case .more: return "ellipsis.circle"
        case .inspector: return "sidebar.right"
        }
    }

    var helpText: String {
        switch self {
        case .search: return "展开即时搜索框过滤当前表格记录"
        case .filter: return "打开筛选条件面板"
        case .statusSort: return "多列排序与清除筛选状态"
        case .modeSwitcher: return "切换轻量清单 / 项目工程与多视图模式"
        case .views: return "切换、保存或管理当前表视图"
        case .group: return "按字段分组折叠当前表格"
        case .tableStyle: return "切换表格视觉风格"
        case .columnWidth: return "切换列宽分布模式"
        case .focusMode: return "切换专注模式"
        case .fields: return "管理字段显示、顺序与系统列"
        case .stats: return "查看当前表格统计信息"
        case .summary: return "配置底部列汇总指标"
        case .export: return "导出 CSV / TSV 或复制到剪贴板"
        case .baseline: return "创建、对比或安全回滚里程碑基线（项目工程模式）"
        case .quickTodo: return "新建仅写入 focal.mtable 的轻量待办"
        case .newTask: return "新建单任务 .md 文件到 inbox/ 或指定项目目录 (⌘N)"
        case .syncMarkdown: return "重新双向同步工作区 .md 文件与 focal.mtable"
        case .undo: return "撤销上一字节级编辑"
        case .redo: return "重做字节级编辑"
        case .reindex: return "重新扫描工作区文件索引"
        case .workspaceStatus: return "查看视图配置状态或初始化工作区目录"
        case .settings: return "打开 Focal 设置 (⌘,)"
        case .more: return "展开按分类分组的更多工具面板（固定倒数第二）"
        case .inspector: return "展开或收起右侧记录详情检查器"
        }
    }

    var isDefaultVisible: Bool {
        switch self {
        case .search, .filter, .modeSwitcher, .newTask, .syncMarkdown, .settings, .more, .inspector:
            return true
        default:
            return false
        }
    }

    var isCompactVisible: Bool {
        switch self {
        case .modeSwitcher, .newTask, .syncMarkdown, .settings, .more, .inspector:
            return true
        default:
            return false
        }
    }

    /// Locked items cannot be hidden so users can never strand themselves without key entry points.
    var isLockedVisible: Bool { self == .settings || self == .more }

    /// Fixed penultimate item sits immediately before the rightmost inspector toggle.
    var isFixedPenultimate: Bool { self == .more }

    /// Default rightmost anchor item stays aligned to the trailing edge unless explicitly moved.
    var isDefaultRightmost: Bool { self == .inspector }

    /// Whether the item requires an active MTable workspace pane.
    var requiresMTable: Bool {
        switch self {
        case .search, .filter, .statusSort, .modeSwitcher, .views, .group,
             .tableStyle, .columnWidth, .focusMode, .fields, .stats, .summary,
             .export, .baseline, .quickTodo, .syncMarkdown:
            return true
        default:
            return false
        }
    }
}

/// Persists expanded/collapsed state of each `FocalToolbarCategory` inside the "更多" popover.
@MainActor
final class FocalToolbarMoreExpansionStore: ObservableObject {
    static let shared = FocalToolbarMoreExpansionStore()
    static let userDefaultsKey = "focal.toolbar.more.expandedCategories.v1"

    @Published private(set) var expandedCategories: Set<FocalToolbarCategory>

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = FocalToolbarMoreExpansionStore.userDefaultsKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let saved = defaults.stringArray(forKey: storageKey) {
            self.expandedCategories = Set(saved.compactMap(FocalToolbarCategory.init(rawValue:)))
        } else {
            self.expandedCategories = Set(FocalToolbarCategory.allCases)
        }
    }

    func isExpanded(_ category: FocalToolbarCategory) -> Bool {
        expandedCategories.contains(category)
    }

    func setExpanded(_ expanded: Bool, for category: FocalToolbarCategory) {
        if expanded {
            guard expandedCategories.insert(category).inserted else { return }
        } else {
            guard expandedCategories.remove(category) != nil else { return }
        }
        defaults.set(expandedCategories.map(\.rawValue).sorted(), forKey: storageKey)
    }
}
#endif
