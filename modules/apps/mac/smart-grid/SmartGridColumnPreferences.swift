#if os(macOS)
import Combine
import Foundation

/// Persists per-view visible SmartGrid columns in `UserDefaults` and notifies SwiftUI/AppKit pickers.
@MainActor
final class SmartGridColumnPreferences: ObservableObject {
    static let shared = SmartGridColumnPreferences()

    static let lockedColumnKeys: Set<String> = ["title"]
    static let baseColumnKeys: [String] = [
        "status", "title", "priority", "due", "scheduled", "done", "remind",
        "est", "act", "tags", "project", "section", "recurrence", "linenumber", "anchor",
    ]

    private static let keyPrefix = "focal.smartgrid.columns.v1."
    private let defaults: UserDefaults

    @Published private(set) var revision: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Returns ordered base + view-specific extra keys (e.g. `module`) for column picker menus.
    static func menuBaseColumnKeys(including viewBaseColumns: [String]) -> [String] {
        var result = baseColumnKeys
        var seen = Set(result.map { $0.lowercased() })
        let mgmtSet = Set(SmartGridColumnRegistry.managementColumnKeys.map { $0.lowercased() })
        for raw in viewBaseColumns {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.lowercased()
            guard !trimmed.isEmpty, !mgmtSet.contains(normalized), seen.insert(normalized).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    func effectiveColumns(for viewID: String, baseColumns: [String]) -> [String] {
        let storageKey = Self.storageKey(for: viewID)
        let raw = defaults.stringArray(forKey: storageKey)
            ?? (baseColumns.isEmpty ? SmartGridColumnRegistry.fallbackKeys : baseColumns)
        return Self.normalizedColumns(raw)
    }

    func hasCustomColumns(for viewID: String) -> Bool {
        defaults.stringArray(forKey: Self.storageKey(for: viewID)) != nil
    }

    func isColumnVisible(_ key: String, viewID: String, baseColumns: [String]) -> Bool {
        let target = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return effectiveColumns(for: viewID, baseColumns: baseColumns)
            .contains { $0.lowercased() == target }
    }

    func toggleColumn(_ key: String, viewID: String, baseColumns: [String]) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased()
        guard !trimmed.isEmpty, !Self.lockedColumnKeys.contains(normalized) else { return }

        var current = effectiveColumns(for: viewID, baseColumns: baseColumns)
        if let index = current.firstIndex(where: { $0.lowercased() == normalized }) {
            current.remove(at: index)
        } else if normalized == "status" {
            current.insert(trimmed, at: 0)
        } else {
            current.append(trimmed)
        }
        defaults.set(Self.normalizedColumns(current), forKey: Self.storageKey(for: viewID))
        revision &+= 1
    }

    func resetToDefault(viewID: String) {
        let storageKey = Self.storageKey(for: viewID)
        guard defaults.object(forKey: storageKey) != nil else { return }
        defaults.removeObject(forKey: storageKey)
        revision &+= 1
    }

    private static func storageKey(for viewID: String) -> String {
        let trimmed = viewID.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(keyPrefix)\(trimmed.isEmpty ? "default" : trimmed)"
    }

    private static func normalizedColumns(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(raw.count + 1)
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.lowercased()
            guard !trimmed.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(trimmed)
        }
        if !seen.contains("title") {
            let insertIndex = result.first?.lowercased() == "status" ? min(1, result.count) : 0
            result.insert("title", at: insertIndex)
        }
        return result
    }
}
#endif
