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

        let missingRegular = FocalToolbarItemID.allCases.filter { !$0.isDefaultRightmost && !$0.isFixedPenultimate && !seen.contains($0) }
        let missingPenultimate = FocalToolbarItemID.allCases.filter { $0.isFixedPenultimate && !seen.contains($0) }
        let missingRightmost = FocalToolbarItemID.allCases.filter { $0.isDefaultRightmost && !seen.contains($0) }

        if !missingRegular.isEmpty {
            let insertionIndex = result.firstIndex(where: { $0.isFixedPenultimate || $0.isDefaultRightmost }) ?? result.count
            result.insert(contentsOf: missingRegular, at: insertionIndex)
        }
        if !missingPenultimate.isEmpty {
            let insertionIndex = result.firstIndex(where: { $0.isDefaultRightmost }) ?? result.count
            result.insert(contentsOf: missingPenultimate, at: insertionIndex)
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
