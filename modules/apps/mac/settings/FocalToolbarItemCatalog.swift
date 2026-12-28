#if os(macOS)
import Foundation

/// Strongly-typed functional categories governing Focal's single-row top toolbar and Settings pane.
enum FocalToolbarCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case viewLayout
    case searchAnalytics
    case recordEditing
    case syncVersion
    case systemAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .viewLayout: return "视图与布局"
        case .searchAnalytics: return "检索与分析"
        case .recordEditing: return "记录与编辑"
        case .syncVersion: return "同步与版本"
        case .systemAI: return "系统与 AI"
        }
    }

    var iconName: String {
        switch self {
        case .viewLayout: return "rectangle.3.group"
        case .searchAnalytics: return "magnifyingglass"
        case .recordEditing: return "square.and.pencil"
        case .syncVersion: return "arrow.triangle.2.circlepath"
        case .systemAI: return "sparkles"
        }
    }

    var summary: String {
        switch self {
        case .viewLayout: return "模式、视图、字段、分组与排版外观"
        case .searchAnalytics: return "即时搜索、筛选、统计与公式汇总"
        case .recordEditing: return "新建任务、轻量待办与撤销重做"
        case .syncVersion: return "双向同步、索引刷新、基线对比与导出"
        case .systemAI: return "工作区状态、甜圈助手、设置、更多与详情检查器"
        }
    }

    var searchKeywords: [String] {
        switch self {
        case .viewLayout: return ["视图", "布局", "模式", "字段", "分组", "风格", "列宽", "纸张宽度", "专注", "view", "layout"]
        case .searchAnalytics: return ["搜索", "检索", "筛选", "统计", "汇总", "公式", "search", "filter", "stats", "fx"]
        case .recordEditing: return ["新建", "任务", "待办", "撤销", "重做", "编辑", "task", "todo", "undo", "redo"]
        case .syncVersion: return ["同步", "索引", "基线", "版本", "导出", "sync", "reindex", "baseline", "export"]
        case .systemAI: return ["系统", "AI", "甜圈", "设置", "更多", "检查器", "详情", "settings", "more", "inspector"]
        }
    }
}

/// Strongly-typed identifiers for every item in Focal's unified single-row top toolbar.
/// Case declaration order defines the default grouped ordering with `more` second-to-last and `inspector` last.
enum FocalToolbarItemID: String, CaseIterable, Codable, Identifiable, Sendable {
    // 1. 视图与布局
    case modeSwitcher
    case viewSwitcher
    case fields
    case groupBy
    case tableStyle
    case columnWidth
    case focusMode

    // 2. 检索与分析
    case search
    case filter
    case stats
    case fxSummary

    // 3. 记录与编辑
    case newTask
    case quickTodo
    case undo
    case redo

    // 4. 同步与版本
    case syncMarkdown
    case reindex
    case baseline
    case export

    // 5. 系统与 AI
    case workspaceStatus
    case donutAssistant
    case settings
    case more
    case inspector

    var id: String { rawValue }

    var category: FocalToolbarCategory {
        switch self {
        case .modeSwitcher, .viewSwitcher, .fields, .groupBy, .tableStyle, .columnWidth, .focusMode:
            return .viewLayout
        case .search, .filter, .stats, .fxSummary:
            return .searchAnalytics
        case .newTask, .quickTodo, .undo, .redo:
            return .recordEditing
        case .syncMarkdown, .reindex, .baseline, .export:
            return .syncVersion
        case .workspaceStatus, .donutAssistant, .settings, .more, .inspector:
            return .systemAI
        }
    }

    var title: String {
        switch self {
        case .modeSwitcher: return "模式切换"
        case .viewSwitcher: return "视图切换"
        case .fields: return "字段管理"
        case .groupBy: return "分组"
        case .tableStyle: return "表格风格"
        case .columnWidth: return "列宽/纸张宽度"
        case .focusMode: return "专注模式"
        case .search: return "即时搜索"
        case .filter: return "筛选"
        case .stats: return "统计"
        case .fxSummary: return "f(x) 汇总"
        case .newTask: return "新建任务"
        case .quickTodo: return "轻量待办"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .syncMarkdown: return "同步 .md"
        case .reindex: return "刷新索引"
        case .baseline: return "基线对比"
        case .export: return "导出"
        case .workspaceStatus: return "工作区状态"
        case .donutAssistant: return "甜圈助手"
        case .settings: return "设置"
        case .more: return "更多"
        case .inspector: return "记录详情"
        }
    }

    var iconName: String {
        switch self {
        case .modeSwitcher: return "checklist"
        case .viewSwitcher: return "rectangle.stack"
        case .fields: return "slider.horizontal.3"
        case .groupBy: return "square.stack.3d.up"
        case .tableStyle: return "tablecells"
        case .columnWidth: return "arrow.left.and.right"
        case .focusMode: return "arrow.up.left.and.arrow.down.right"
        case .search: return "magnifyingglass"
        case .filter: return "line.3.horizontal.decrease.circle"
        case .stats: return "chart.bar"
        case .fxSummary: return "function"
        case .newTask: return "plus"
        case .quickTodo: return "plus.circle"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .syncMarkdown: return "arrow.triangle.2.circlepath"
        case .reindex: return "arrow.clockwise"
        case .baseline: return "clock.arrow.circlepath"
        case .export: return "square.and.arrow.up"
        case .workspaceStatus: return "folder.badge.plus"
        case .donutAssistant: return "sparkles"
        case .settings: return "gearshape"
        case .more: return "ellipsis.circle"
        case .inspector: return "sidebar.right"
        }
    }

    var helpText: String {
        switch self {
        case .modeSwitcher: return "切换轻量清单 / 项目工程视图模式"
        case .viewSwitcher: return "切换或管理工作区多视图与标签页"
        case .fields: return "显示、隐藏或调整字段顺序"
        case .groupBy: return "按状态、项目或自定义字段分组"
        case .tableStyle: return "调整表格密度、斑马纹与行高样式"
        case .columnWidth: return "调整列宽适配或阅读纸张宽度"
        case .focusMode: return "隐藏干扰元素进入专注浏览"
        case .search: return "即时搜索标题、内容与属性 (⌘F)"
        case .filter: return "按条件组合筛选当前视图记录"
        case .stats: return "查看状态分布与完成率统计"
        case .fxSummary: return "配置列尾 f(x) 聚合汇总规则"
        case .newTask: return "新建单任务 .md 文件到 inbox/ 或指定目录 (⌘N)"
        case .quickTodo: return "新建仅写入 focal.mtable 的轻量待办"
        case .undo: return "撤销上一字节级编辑"
        case .redo: return "重做字节级编辑"
        case .syncMarkdown: return "重新双向同步工作区 .md 文件与 focal.mtable"
        case .reindex: return "重新扫描工作区文件索引"
        case .baseline: return "创建、对比或安全回滚里程碑基线"
        case .export: return "导出当前视图或任务数据集"
        case .workspaceStatus: return "查看视图配置状态或初始化工作区目录"
        case .donutAssistant: return "唤起甜圈 AI 助手面板"
        case .settings: return "打开 Focal 设置 (⌘,)"
        case .more: return "按分类展开收起次级与溢出工具"
        case .inspector: return "展开或收起右侧记录详情检查器"
        }
    }

    /// 2A default preset: only search, filter, viewSwitcher, newTask, settings + trailing `more` & `inspector`.
    var isDefaultVisible: Bool {
        switch self {
        case .search, .filter, .viewSwitcher, .newTask, .settings, .more, .inspector:
            return true
        default:
            return false
        }
    }

    /// Ultra-compact preset keeps only core entry points and required trailing anchors.
    var isCompactVisible: Bool {
        switch self {
        case .search, .newTask, .settings, .more, .inspector:
            return true
        default:
            return false
        }
    }

    /// Locked items cannot be hidden so users can never lose Settings or the `more` overflow drawer.
    var isLockedVisible: Bool { self == .settings || self == .more }

    /// `more` stays fixed immediately before the rightmost inspector anchor.
    var isPinnedSecondToLast: Bool { self == .more }

    /// Rightmost anchor stays aligned to the trailing edge of the top toolbar.
    var isDefaultRightmost: Bool { self == .inspector }

    /// Trailing pinned anchors (`more` and `inspector`) do not move inside the customizable region.
    var isReorderable: Bool { !isPinnedSecondToLast && !isDefaultRightmost }
}
#endif
