#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel

/// Pure headless candidate builder, fuzzy matcher, and DAG anti-cycle filter
/// shared by `FocalTaskReferencePickerPopover` and CLT verification tests.
enum FocalTaskReferencePickerModel {
    struct Candidate: Sendable, Equatable {
        let rowID: RowID
        let uid: String
        let code: String
        let title: String
        let status: String
        let depth: Int

        var storageID: String { uid.isEmpty ? rowID.rawValue : uid }
        var displayTitle: String { title.isEmpty ? "（未命名任务）" : title }
        var displayMeta: String {
            if !code.isEmpty && !uid.isEmpty { return "\(code) · \(uid)" }
            return !uid.isEmpty ? uid : (!code.isEmpty ? code : rowID.rawValue)
        }
    }

    static func buildCandidates(
        rows: [(id: RowID, rawCells: [ColumnID: String?])],
        excludingRowID: RowID,
        excludeDescendants: Bool,
        excludeDependents: Bool = false
    ) -> [Candidate] {
        var rowByID: [RowID: (id: RowID, rawCells: [ColumnID: String?])] = [:]
        var idByToken: [String: RowID] = [:]
        for row in rows {
            rowByID[row.id] = row
            idByToken[row.id.rawValue] = row.id
            if let uid = nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) {
                idByToken[uid] = row.id
            }
        }

        var childrenByParent: [RowID: [RowID]] = [:]
        var roots: [RowID] = []
        for row in rows {
            let rawParent = nonEmpty(row.rawCells[FocalMTableColumns.parentID] ?? nil)
            if let rawParent, let parentID = idByToken[rawParent], parentID != row.id {
                childrenByParent[parentID, default: []].append(row.id)
            } else {
                roots.append(row.id)
            }
        }

        var excluded: Set<RowID> = [excludingRowID]
        if excludeDescendants {
            var queue: [RowID] = [excludingRowID]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                for child in childrenByParent[current] ?? [] where excluded.insert(child).inserted {
                    queue.append(child)
                }
            }
        }
        if excludeDependents {
            var dependentsByTarget: [RowID: [RowID]] = [:]
            for row in rows {
                let rawDeps = nonEmpty(row.rawCells[FocalMTableColumns.dependsOn] ?? nil) ?? ""
                for token in parseCommaIDs(rawDeps) {
                    if let target = idByToken[token], target != row.id {
                        dependentsByTarget[target, default: []].append(row.id)
                    }
                }
            }
            var queue: [RowID] = [excludingRowID]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                for dep in dependentsByTarget[current] ?? [] where excluded.insert(dep).inserted {
                    queue.append(dep)
                }
            }
        }

        var ordered: [Candidate] = []
        var visited: Set<RowID> = []
        func visit(_ rowID: RowID, depth: Int) {
            guard visited.insert(rowID).inserted, let row = rowByID[rowID] else { return }
            if !excluded.contains(rowID) {
                let uid = nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) ?? ""
                let code = nonEmpty(row.rawCells[FocalMTableColumns.code] ?? nil) ?? ""
                let title = nonEmpty(row.rawCells[FocalMTableColumns.title] ?? nil) ?? ""
                let status = (nonEmpty(row.rawCells[FocalMTableColumns.status] ?? nil) ?? "todo").lowercased()
                ordered.append(Candidate(rowID: rowID, uid: uid, code: code, title: title, status: status, depth: depth))
            }
            for child in childrenByParent[rowID] ?? [] {
                visit(child, depth: depth + 1)
            }
        }
        for root in roots { visit(root, depth: 0) }
        for row in rows where !visited.contains(row.id) { visit(row.id, depth: 0) }
        return ordered
    }

    static func filter(candidates: [Candidate], query: String) -> [Candidate] {
        let tokens = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return candidates }
        return candidates.filter { item in
            let haystack = "\(item.title) \(item.uid) \(item.code) \(item.rowID.rawValue)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    static func parseCommaIDs(_ raw: String) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for part in raw.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" }) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted { out.append(trimmed) }
        }
        return out
    }

    static func formatCommaIDs(_ ids: [String]) -> String {
        var seen: Set<String> = []
        var ordered: [String] = []
        for id in ids {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, seen.insert(trimmed).inserted { ordered.append(trimmed) }
        }
        return ordered.joined(separator: ", ")
    }

    static func statusColor(_ status: String) -> NSColor {
        switch status.lowercased() {
        case "done": return .systemGreen
        case "doing": return .systemBlue
        case "blocked": return .systemOrange
        case "canceled": return .systemRed
        default: return .secondaryLabelColor
        }
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
#endif
