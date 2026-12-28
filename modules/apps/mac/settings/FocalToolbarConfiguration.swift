#if os(macOS)
import Combine
import Foundation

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
    /// 1) drops deprecated unknown IDs; 2) preserves order and deduplicates customizable items;
    /// 3) appends missing customizable items before trailing anchors;
    /// 4) guarantees `more` is fixed second-to-last and `inspector` is last;
    /// 5) forces `isLockedVisible` (`settings`, `more`) to stay visible.
    static func normalizeItems(_ orderedRaw: [String], hiddenRaw: [String]) -> FocalToolbarConfiguration {
        var seen = Set<FocalToolbarItemID>()
        var customizable: [FocalToolbarItemID] = []
        customizable.reserveCapacity(FocalToolbarItemID.allCases.count)

        for raw in orderedRaw {
            guard let item = FocalToolbarItemID(rawValue: raw), seen.insert(item).inserted else { continue }
            if item.isReorderable {
                customizable.append(item)
            }
        }

        let missingCustomizable = FocalToolbarItemID.allCases.filter { $0.isReorderable && !seen.contains($0) }
        customizable.append(contentsOf: missingCustomizable)

        let pinnedSecondToLast = FocalToolbarItemID.allCases.filter(\.isPinnedSecondToLast)
        let rightmost = FocalToolbarItemID.allCases.filter(\.isDefaultRightmost)
        let finalOrder = customizable + pinnedSecondToLast + rightmost

        var hidden = Set<FocalToolbarItemID>()
        for raw in hiddenRaw {
            guard let item = FocalToolbarItemID(rawValue: raw), !item.isLockedVisible else { continue }
            hidden.insert(item)
        }

        return FocalToolbarConfiguration(rawNormalizedOrder: finalOrder, hiddenItemIDs: hidden)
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
    var overflowItems: [FocalToolbarItemID] { orderedItemIDs.filter { !isVisible($0) } }
    var visibleCount: Int { visibleOrderedItems.count }
    var overflowCount: Int { overflowItems.count }

    func items(in category: FocalToolbarCategory) -> [FocalToolbarItemID] {
        orderedItemIDs.filter { $0.category == category }
    }

    func visibleItems(in category: FocalToolbarCategory) -> [FocalToolbarItemID] {
        items(in: category).filter { isVisible($0) }
    }

    func hiddenItems(in category: FocalToolbarCategory) -> [FocalToolbarItemID] {
        items(in: category).filter { !isVisible($0) }
    }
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
    var overflowItems: [FocalToolbarItemID] { configuration.overflowItems }
    var visibleCount: Int { configuration.visibleCount }
    var overflowCount: Int { configuration.overflowCount }
    var totalCount: Int { FocalToolbarItemID.allCases.count }

    private var customizableItems: [FocalToolbarItemID] { orderedItems.filter(\.isReorderable) }

    func isVisible(_ item: FocalToolbarItemID) -> Bool { configuration.isVisible(item) }
    func items(in category: FocalToolbarCategory) -> [FocalToolbarItemID] { configuration.items(in: category) }
    func visibleItems(in category: FocalToolbarCategory) -> [FocalToolbarItemID] { configuration.visibleItems(in: category) }
    func hiddenItems(in category: FocalToolbarCategory) -> [FocalToolbarItemID] { configuration.hiddenItems(in: category) }

    func toggleableItems(in category: FocalToolbarCategory) -> [FocalToolbarItemID] {
        items(in: category).filter { !$0.isLockedVisible }
    }

    func canShowAll(in category: FocalToolbarCategory) -> Bool {
        toggleableItems(in: category).contains { !isVisible($0) }
    }

    func canHideAll(in category: FocalToolbarCategory) -> Bool {
        toggleableItems(in: category).contains { isVisible($0) }
    }

    func canMoveUp(_ item: FocalToolbarItemID) -> Bool {
        guard item.isReorderable else { return false }
        return customizableItems.firstIndex(of: item).map { $0 > 0 } ?? false
    }

    func canMoveDown(_ item: FocalToolbarItemID) -> Bool {
        guard item.isReorderable else { return false }
        let list = customizableItems
        return list.firstIndex(of: item).map { $0 < list.count - 1 } ?? false
    }

    func setVisible(_ isVisible: Bool, for item: FocalToolbarItemID) {
        guard !item.isLockedVisible else { return }
        var next = configuration
        if isVisible { next.hiddenItemIDs.remove(item) } else { next.hiddenItemIDs.insert(item) }
        apply(next)
    }

    func setCategoryVisible(_ isVisible: Bool, for category: FocalToolbarCategory) {
        var next = configuration
        for item in toggleableItems(in: category) {
            if isVisible { next.hiddenItemIDs.remove(item) } else { next.hiddenItemIDs.insert(item) }
        }
        apply(next)
    }

    func moveItem(_ item: FocalToolbarItemID, to target: FocalToolbarItemID, insertAfter: Bool) {
        guard item.isReorderable, item != target else { return }
        var order = customizableItems
        guard let sourceIndex = order.firstIndex(of: item) else { return }
        order.remove(at: sourceIndex)
        if let targetIndex = order.firstIndex(of: target) {
            order.insert(item, at: insertAfter ? targetIndex + 1 : targetIndex)
        } else {
            order.append(item)
        }
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveUp(_ item: FocalToolbarItemID) {
        guard item.isReorderable else { return }
        var order = customizableItems
        guard let index = order.firstIndex(of: item), index > 0 else { return }
        order.swapAt(index, index - 1)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveDown(_ item: FocalToolbarItemID) {
        guard item.isReorderable else { return }
        var order = customizableItems
        guard let index = order.firstIndex(of: item), index < order.count - 1 else { return }
        order.swapAt(index, index + 1)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveToFront(_ item: FocalToolbarItemID) {
        guard item.isReorderable else { return }
        var order = customizableItems
        guard let index = order.firstIndex(of: item), index > 0 else { return }
        order.remove(at: index)
        order.insert(item, at: 0)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func moveToBack(_ item: FocalToolbarItemID) {
        guard item.isReorderable else { return }
        var order = customizableItems
        guard let index = order.firstIndex(of: item), index < order.count - 1 else { return }
        order.remove(at: index)
        order.append(item)
        apply(FocalToolbarConfiguration(orderedItemIDs: order, hiddenItemIDs: configuration.hiddenItemIDs))
    }

    func applyAllVisible() {
        apply(FocalToolbarConfiguration(orderedItemIDs: orderedItems, hiddenItemIDs: []))
    }

    func applyCompactPreset() {
        apply(FocalToolbarConfiguration(orderedItemIDs: orderedItems, hiddenItemIDs: FocalToolbarConfiguration.compactHiddenItemIDs))
    }

    func resetToDefault() {
        apply(.defaultConfiguration)
    }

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
