#if os(macOS)
import Combine
import Foundation

/// Strongly-typed identifiers for every customizable item in Focal's main macOS toolbar.
enum FocalToolbarItemID: String, CaseIterable, Codable, Identifiable, Sendable {
    case modeSwitcher
    case baseline
    case quickTodo
    case newTask
    case syncMarkdown
    case undo
    case redo
    case reindex
    case workspaceStatus
    case settings
    case inspector

    var id: String { rawValue }

    var title: String {
        switch self {
        case .modeSwitcher: return "模式切换"
        case .baseline: return "基线对比"
        case .quickTodo: return "轻量待办"
        case .newTask: return "新建任务"
        case .syncMarkdown: return "同步 .md"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .reindex: return "刷新索引"
        case .workspaceStatus: return "工作区状态"
        case .settings: return "设置"
        case .inspector: return "记录详情"
        }
    }

    var iconName: String {
        switch self {
        case .modeSwitcher: return "checklist"
        case .baseline: return "clock.arrow.circlepath"
        case .quickTodo: return "plus.circle"
        case .newTask: return "plus"
        case .syncMarkdown: return "arrow.triangle.2.circlepath"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .reindex: return "arrow.clockwise"
        case .workspaceStatus: return "folder.badge.plus"
        case .settings: return "gearshape"
        case .inspector: return "sidebar.right"
        }
    }

    var helpText: String {
        switch self {
        case .modeSwitcher: return "切换轻量清单 / 项目工程视图模式"
        case .baseline: return "创建、对比或安全回滚里程碑基线（项目工程模式）"
        case .quickTodo: return "新建仅写入 focal.mtable 的轻量待办"
        case .newTask: return "新建单任务 .md 文件到 inbox/ 或指定项目目录 (⌘N)"
        case .syncMarkdown: return "重新双向同步工作区 .md 文件与 focal.mtable"
        case .undo: return "撤销上一字节级编辑"
        case .redo: return "重做字节级编辑"
        case .reindex: return "重新扫描工作区文件索引"
        case .workspaceStatus: return "查看视图配置状态或初始化工作区目录"
        case .settings: return "打开 Focal 设置 (⌘,)"
        case .inspector: return "展开或收起右侧记录详情检查器"
        }
    }

    var isDefaultVisible: Bool { true }

    var isCompactVisible: Bool {
        switch self {
        case .modeSwitcher, .newTask, .syncMarkdown, .settings, .inspector: return true
        default: return false
        }
    }

    /// Locked items cannot be hidden so users can never strand themselves without key entry points.
    var isLockedVisible: Bool { self == .settings }

    /// Default rightmost anchor item stays aligned to the trailing edge unless explicitly moved.
    var isDefaultRightmost: Bool { self == .inspector }
}

/// Persisted ordering and visibility configuration with cross-version self-healing normalization.
struct FocalToolbarConfiguration: Codable, Equatable, Sendable {
    var orderedItemIDs: [FocalToolbarItemID]
    var hiddenItemIDs: Set<FocalToolbarItemID>

    private enum CodingKeys: String, CodingKey {
        case orderedItemIDs
        case hiddenItemIDs
    }

    static let defaultConfiguration = FocalToolbarConfiguration(
        orderedItemIDs: FocalToolbarItemID.allCases,
        hiddenItemIDs: Set(FocalToolbarItemID.allCases.filter { !$0.isDefaultVisible && !$0.isLockedVisible })
    )

    static let compactHiddenItemIDs: Set<FocalToolbarItemID> = Set(
        FocalToolbarItemID.allCases.filter { !$0.isCompactVisible && !$0.isLockedVisible }
    )

    init(orderedItemIDs: [FocalToolbarItemID], hiddenItemIDs: Set<FocalToolbarItemID>) {
        let normalized = Self.normalizeItems(
            orderedItemIDs.map(\.rawValue),
            hiddenRaw: hiddenItemIDs.map(\.rawValue)
        )
        self.orderedItemIDs = normalized.orderedItemIDs
        self.hiddenItemIDs = normalized.hiddenItemIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = try container.decodeIfPresent([String].self, forKey: .orderedItemIDs) ?? []
        let rawHidden = try container.decodeIfPresent([String].self, forKey: .hiddenItemIDs) ?? []
        let normalized = Self.normalizeItems(rawOrder, hiddenRaw: rawHidden)
        self.orderedItemIDs = normalized.orderedItemIDs
        self.hiddenItemIDs = normalized.hiddenItemIDs
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(orderedItemIDs.map(\.rawValue), forKey: .orderedItemIDs)
        try container.encode(hiddenItemIDs.map(\.rawValue).sorted(), forKey: .hiddenItemIDs)
    }

    /// Self-heals stored toolbar configs across app versions:
    /// 1) drops deprecated unknown IDs; 2) preserves order and deduplicates;
    /// 3) appends new non-rightmost items before trailing `isDefaultRightmost` anchors;
    /// 4) forces `isLockedVisible` items to remain visible.
    static func normalizeItems(_ orderedRaw: [String], hiddenRaw: [String]) -> FocalToolbarConfiguration {
        var seen = Set<FocalToolbarItemID>()
        var result: [FocalToolbarItemID] = []
        result.reserveCapacity(FocalToolbarItemID.allCases.count)

        for raw in orderedRaw {
            guard let item = FocalToolbarItemID(rawValue: raw), seen.insert(item).inserted else { continue }
            result.append(item)
        }

        let missingRegular = FocalToolbarItemID.allCases.filter { !$0.isDefaultRightmost && !seen.contains($0) }
        let missingRightmost = FocalToolbarItemID.allCases.filter { $0.isDefaultRightmost && !seen.contains($0) }

        if !missingRegular.isEmpty {
            let insertionIndex = result.firstIndex(where: { $0.isDefaultRightmost }) ?? result.count
            result.insert(contentsOf: missingRegular, at: insertionIndex)
        }
        result.append(contentsOf: missingRightmost)

        var hidden = Set<FocalToolbarItemID>()
        for raw in hiddenRaw {
            guard let item = FocalToolbarItemID(rawValue: raw), !item.isLockedVisible else { continue }
            hidden.insert(item)
        }

        return FocalToolbarConfiguration(rawNormalizedOrder: result, hiddenItemIDs: hidden)
    }

    private init(rawNormalizedOrder: [FocalToolbarItemID], hiddenItemIDs: Set<FocalToolbarItemID>) {
        self.orderedItemIDs = rawNormalizedOrder
        self.hiddenItemIDs = hiddenItemIDs
    }

    func normalized() -> FocalToolbarConfiguration {
        Self.normalizeItems(orderedItemIDs.map(\.rawValue), hiddenRaw: hiddenItemIDs.map(\.rawValue))
    }

    func isVisible(_ item: FocalToolbarItemID) -> Bool {
        item.isLockedVisible || !hiddenItemIDs.contains(item)
    }

    var visibleOrderedItems: [FocalToolbarItemID] { orderedItemIDs.filter { isVisible($0) } }
    var visibleCount: Int { visibleOrderedItems.count }
}

/// Persistent instant-apply store synchronizing Settings customization and main workspace toolbar.
@MainActor
final class FocalToolbarStore: ObservableObject {
    static let shared = FocalToolbarStore()
    static let userDefaultsKey = "focal.mac.toolbarConfiguration.v1"

    @Published private(set) var configuration: FocalToolbarConfiguration

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = FocalToolbarStore.userDefaultsKey) {
        self.defaults = defaults
        self.storageKey = storageKey
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(FocalToolbarConfiguration.self, from: data) {
            self.configuration = decoded.normalized()
        } else {
            self.configuration = .defaultConfiguration
        }
    }

    var orderedItems: [FocalToolbarItemID] { configuration.orderedItemIDs }
    var visibleOrderedItems: [FocalToolbarItemID] { configuration.visibleOrderedItems }
    var visibleCount: Int { configuration.visibleCount }
    var totalCount: Int { FocalToolbarItemID.allCases.count }

    func isVisible(_ item: FocalToolbarItemID) -> Bool { configuration.isVisible(item) }
    func canMoveUp(_ item: FocalToolbarItemID) -> Bool { orderedItems.firstIndex(of: item).map { $0 > 0 } ?? false }
    func canMoveDown(_ item: FocalToolbarItemID) -> Bool { orderedItems.firstIndex(of: item).map { $0 < orderedItems.count - 1 } ?? false }

    func setVisible(_ isVisible: Bool, for item: FocalToolbarItemID) {
        guard !item.isLockedVisible else { return }
        var next = configuration
        if isVisible { next.hiddenItemIDs.remove(item) } else { next.hiddenItemIDs.insert(item) }
        apply(next)
    }

    func moveItem(_ item: FocalToolbarItemID, to target: FocalToolbarItemID, insertAfter: Bool) {
        guard item != target else { return }
        var order = orderedItems
        guard let sourceIndex = order.firstIndex(of: item) else { return }
        order.remove(at: sourceIndex)
        guard let targetIndex = order.firstIndex(of: target) else { return }
        order.insert(item, at: insertAfter ? targetIndex + 1 : targetIndex)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveUp(_ item: FocalToolbarItemID) {
        var order = orderedItems
        guard let index = order.firstIndex(of: item), index > 0 else { return }
        order.swapAt(index, index - 1)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveDown(_ item: FocalToolbarItemID) {
        var order = orderedItems
        guard let index = order.firstIndex(of: item), index < order.count - 1 else { return }
        order.swapAt(index, index + 1)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveToFront(_ item: FocalToolbarItemID) {
        var order = orderedItems
        guard let index = order.firstIndex(of: item), index > 0 else { return }
        order.remove(at: index); order.insert(item, at: 0)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveToBack(_ item: FocalToolbarItemID) {
        var order = orderedItems
        guard let index = order.firstIndex(of: item), index < order.count - 1 else { return }
        order.remove(at: index); order.append(item)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func applyAllVisible() { apply(FocalToolbarConfiguration(orderedItemIDs: orderedItems, hiddenItemIDs: [])) }
    func applyCompactPreset() { apply(FocalToolbarConfiguration(orderedItemIDs: orderedItems, hiddenItemIDs: FocalToolbarConfiguration.compactHiddenItemIDs)) }
    func resetToDefault() { apply(.defaultConfiguration) }

    private func apply(_ next: FocalToolbarConfiguration) {
        let normalized = next.normalized()
        guard normalized != configuration else { return }
        configuration = normalized
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
#endif
