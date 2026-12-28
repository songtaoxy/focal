#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

/// Impact summary displayed inside the 5-stage batch delete confirmation sheet.
struct FocalBatchDeleteImpact: Equatable, Sendable {
    struct RowSummary: Identifiable, Equatable, Sendable {
        let id: RowID
        let title: String
        let sourceMDPath: String?
    }

    let targets: [RowSummary]
    let promotedChildren: [RowSummary]

    var rowIDs: [RowID] { targets.map(\.id) }
    var rowCount: Int { targets.count }
    var promotedChildCount: Int { promotedChildren.count }
    var linkedMarkdownPaths: [String] { targets.compactMap(\.sourceMDPath) }
    var linkedMarkdownCount: Int { linkedMarkdownPaths.count }
    var lightweightTodoCount: Int { targets.count - linkedMarkdownCount }
}

/// Multi-row selection state management, impact preflight, batch field updates, and safe delete operations.
@MainActor
extension FocalMacMTableSessionController {
    private static let batchISOFormatter: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt
    }()

    var orderedSelectedRowIDs: [RowID] {
        guard !selectedRowIDs.isEmpty else {
            return selectedRowID.map { [$0] } ?? []
        }
        var ordered: [RowID] = []
        var seen = Set<RowID>()
        for idx in 0..<renderedSnapshot.rowCount {
            if groupHeadersByRowIndex[idx] == nil, let id = renderedSnapshot.rowID(at: idx), selectedRowIDs.contains(id), seen.insert(id).inserted {
                ordered.append(id)
            }
        }
        for row in baseRows where selectedRowIDs.contains(row.id) && seen.insert(row.id).inserted {
            ordered.append(row.id)
        }
        return ordered
    }

    func selectSingleRow(_ rowID: RowID, columnID: ColumnID? = nil) {
        selectedRowID = rowID
        selectedRowIDs = [rowID]
        selectionAnchorRowID = rowID
        if let columnID { selectedColumnID = columnID }
    }

    func toggleRowInSelection(_ rowID: RowID, columnID: ColumnID? = nil) {
        var next = selectedRowIDs
        if next.isEmpty, let existing = selectedRowID { next.insert(existing) }
        if next.contains(rowID) {
            next.remove(rowID)
            selectedRowID = next.first
        } else {
            next.insert(rowID)
            selectedRowID = rowID
            selectionAnchorRowID = rowID
        }
        selectedRowIDs = next
        if let columnID { selectedColumnID = columnID }
    }

    func selectRowRange(to targetRowID: RowID, columnID: ColumnID? = nil) {
        let visibleIDs = visibleRowIDsInOrder()
        guard let targetIdx = visibleIDs.firstIndex(of: targetRowID) else {
            selectSingleRow(targetRowID, columnID: columnID)
            return
        }
        let anchorID = selectionAnchorRowID ?? selectedRowID ?? targetRowID
        let anchorIdx = visibleIDs.firstIndex(of: anchorID) ?? targetIdx
        let lower = min(anchorIdx, targetIdx)
        let upper = max(anchorIdx, targetIdx)
        selectedRowIDs = Set(visibleIDs[lower...upper])
        selectedRowID = targetRowID
        selectionAnchorRowID = anchorID
        if let columnID { selectedColumnID = columnID }
    }

    func selectRows(_ ids: Set<RowID>, anchor: RowID? = nil, focus: RowID? = nil) {
        selectedRowIDs = ids
        selectionAnchorRowID = anchor ?? focus ?? ids.first
        selectedRowID = focus ?? ids.first
    }

    func selectAllVisibleRows() {
        let visible = visibleRowIDsInOrder()
        guard !visible.isEmpty else { return }
        selectedRowIDs = Set(visible)
        if selectionAnchorRowID == nil || !selectedRowIDs.contains(selectionAnchorRowID!) {
            selectionAnchorRowID = visible.first
        }
        if selectedRowID == nil || !selectedRowIDs.contains(selectedRowID!) {
            selectedRowID = visible.first
        }
        lastSyncNote = "已全选 \(visible.count) 条可见任务"
    }

    func clearSelection() {
        selectedRowIDs = []
        selectedRowID = nil
        selectionAnchorRowID = nil
    }

    func pruneStaleSelection() {
        let validIDs = Set(baseRows.map(\.id))
        selectedRowIDs = selectedRowIDs.intersection(validIDs)
        if let current = selectedRowID, !validIDs.contains(current) {
            selectedRowID = selectedRowIDs.first
        }
        if let anchor = selectionAnchorRowID, !validIDs.contains(anchor) {
            selectionAnchorRowID = selectedRowID
        }
    }

    func visibleRowIDsInOrder() -> [RowID] {
        FocalMacGroupRowSupport.dataRowIDs(in: renderedSnapshot, groupHeaders: groupHeadersByRowIndex)
    }

    func computeDeleteImpact(for rowIDs: [RowID]) -> FocalBatchDeleteImpact {
        let rowsByID = Dictionary(uniqueKeysWithValues: baseRows.map { ($0.id, $0) })
        var seen = Set<RowID>()
        var targets: [FocalBatchDeleteImpact.RowSummary] = []
        var targetTokens = Set<String>()
        for id in rowIDs where seen.insert(id).inserted {
            guard let row = rowsByID[id] else { continue }
            targetTokens.insert(id.rawValue)
            let uid = ((row.rawCells[FocalMTableColumns.uid] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !uid.isEmpty { targetTokens.insert(uid) }
            let title = ((row.rawCells[FocalMTableColumns.title] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let relMD = ((row.rawCells[FocalMTableColumns.sourceMD] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            targets.append(.init(id: id, title: title.isEmpty ? id.rawValue : title, sourceMDPath: relMD.isEmpty ? nil : relMD))
        }
        let targetIDSet = Set(targets.map(\.id))
        var promoted: [FocalBatchDeleteImpact.RowSummary] = []
        for row in baseRows where !targetIDSet.contains(row.id) {
            let parentToken = ((row.rawCells[FocalMTableColumns.parentID] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !parentToken.isEmpty && targetTokens.contains(parentToken) {
                let title = ((row.rawCells[FocalMTableColumns.title] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let relMD = ((row.rawCells[FocalMTableColumns.sourceMD] ?? nil) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                promoted.append(.init(id: row.id, title: title.isEmpty ? row.id.rawValue : title, sourceMDPath: relMD.isEmpty ? nil : relMD))
            }
        }
        return FocalBatchDeleteImpact(targets: targets, promotedChildren: promoted)
    }

    func requestDeleteSelectedRows() {
        let ids = orderedSelectedRowIDs
        guard !ids.isEmpty else { return }
        requestDeleteRows(ids)
    }

    func requestDeleteRows(_ rowIDs: [RowID]) {
        let impact = computeDeleteImpact(for: rowIDs)
        guard impact.rowCount > 0 else { return }
        deleteImpactPreview = impact
        isDeleteConfirmPresented = true
    }

    func batchSetStatus(rowIDs: [RowID]? = nil, to status: String) async {
        let targets = rowIDs ?? orderedSelectedRowIDs
        guard !targets.isEmpty else { return }
        let normalized = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var updates: [ColumnID: String?] = [FocalMTableColumns.status: normalized]
        if normalized == "done" {
            updates[FocalMTableColumns.progress] = "100"
            updates[FocalMTableColumns.doneAt] = Self.batchISOFormatter.string(from: Date())
        } else {
            updates[FocalMTableColumns.doneAt] = nil
        }
        await batchUpdateFieldInternal(rowIDs: targets, updates: updates, noteLabel: "状态已设为「\(normalized)」")
    }

    func batchUpdateField(rowIDs: [RowID]? = nil, columnID: ColumnID, value: String?) async {
        let targets = rowIDs ?? orderedSelectedRowIDs
        guard !targets.isEmpty else { return }
        let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalValue = (cleaned?.isEmpty == false) ? cleaned : nil
        if columnID == FocalMTableColumns.status, let status = finalValue {
            await batchSetStatus(rowIDs: targets, to: status)
            return
        }
        var updates: [ColumnID: String?] = [columnID: finalValue]
        if columnID == FocalMTableColumns.progress, let raw = finalValue, let num = Double(raw), num >= 100 {
            updates[FocalMTableColumns.progress] = "100"
            updates[FocalMTableColumns.status] = "done"
            updates[FocalMTableColumns.doneAt] = Self.batchISOFormatter.string(from: Date())
        }
        await batchUpdateFieldInternal(rowIDs: targets, updates: updates, noteLabel: "已批量更新字段")
    }

    @discardableResult
    func deleteSelectedRows(promoteChildrenToRoot: Bool = true, trashLinkedMarkdown: Bool) async -> DeleteRowsReport? {
        let ids = deleteImpactPreview?.rowIDs ?? orderedSelectedRowIDs
        return await deleteRows(ids, promoteChildrenToRoot: promoteChildrenToRoot, trashLinkedMarkdown: trashLinkedMarkdown)
    }

    @discardableResult
    func deleteRows(_ rowIDs: [RowID], promoteChildrenToRoot: Bool = true, trashLinkedMarkdown: Bool) async -> DeleteRowsReport? {
        guard !rowIDs.isEmpty, let coord = syncCoordinator else { return nil }
        do {
            let report = try await coord.deleteRows(
                rowIDs: rowIDs,
                promoteChildrenToRoot: promoteChildrenToRoot,
                trashLinkedMarkdown: trashLinkedMarkdown
            )
            await reloadFromStore(coord)
            pruneStaleSelection()
            deleteImpactPreview = nil
            isDeleteConfirmPresented = false
            var parts = ["已删除 \(report.deletedRowIDs.count) 条"]
            if !report.promotedChildRowIDs.isEmpty { parts.append("提升子任务 \(report.promotedChildRowIDs.count) 条") }
            if !report.trashedMarkdownPaths.isEmpty { parts.append("废纸篓 \(report.trashedMarkdownPaths.count) 个 .md") }
            if !report.retainedMarkdownPaths.isEmpty { parts.append("保留 \(report.retainedMarkdownPaths.count) 个 .md") }
            lastSyncNote = parts.joined(separator: " · ")
            if !report.errors.isEmpty {
                errorMessage = "部分删除操作未完成：\(report.errors.first ?? "")"
            }
            return report
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func batchUpdateFieldInternal(rowIDs: [RowID], updates: [ColumnID: String?], noteLabel: String) async {
        guard let coord = syncCoordinator else { return }
        do {
            let report = try await coord.batchApplyMTableEdit(rowIDs: rowIDs, updates: updates, writeBackImmediately: true)
            await reloadFromStore(coord)
            lastSyncNote = "\(noteLabel)（共 \(report.updatedRowCount) 条）"
            if !report.errors.isEmpty {
                errorMessage = "部分回写失败：\(report.errors.first ?? "")"
            }
        } catch {
            errorMessage = "批量更新失败：\(error.localizedDescription)"
        }
    }
}
#endif
