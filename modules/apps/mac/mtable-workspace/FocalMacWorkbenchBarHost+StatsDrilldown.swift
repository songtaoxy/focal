#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench

/// Handles drilldown callbacks emitted by `TableStatsSheetController` and
/// `WorkspaceMultiViewCanvas.onSelectChartBucket` inside the embedded MTable workbench.
@MainActor
extension FocalMacWorkbenchBarHost.Coordinator {
    func handleStatsDrilldownAction(_ action: TableStatsDrilldownAction, tableID tid: String) {
        let colName = controller.currentTableSchema(for: tid).column(id: action.columnID)?.name ?? "当前列"
        if let rule = action.filterRule() {
            let matchedSuffix = Self.applyColumnFilterRule(rule, tableID: tid, controller: controller, clearMatchingGroupBy: false)
            let detail: String
            switch action {
            case .filterNonEmpty: detail = "筛选非空"
            case .filterEmpty: detail = "筛选为空"
            case .filterEquals(_, let value): detail = "等于「\(value)」筛选"
            case .locateNumericValue, .openChartForColumn: detail = "筛选"
            }
            controller.lastSyncNote = "已按「\(colName)」\(detail)\(matchedSuffix)"
            return
        }
        switch action {
        case .locateNumericValue(let colID, let target, let label):
            locateNumericValueInTable(tableID: tid, columnID: colID, value: target, label: label, columnName: colName)
        case .openChartForColumn(let colID):
            controller.mutateActiveWorkbenchState { state in
                state.groupByColumnID = colID
                state.viewMode = .chart
            }
            controller.lastSyncNote = "已切换至「\(colName)」图表视图"
        default:
            break
        }
    }

    private func locateNumericValueInTable(
        tableID tid: String,
        columnID: ColumnID,
        value: Double,
        label: String,
        columnName: String
    ) {
        if controller.activeWorkbenchState(for: tid).viewMode != .grid {
            controller.mutateActiveWorkbenchState { $0.viewMode = .grid }
        }
        let formatted = TableWorkbenchProjector.formatNumber(value)
        guard let snap = controller.snapshot(for: tid) else {
            controller.lastSyncNote = "未找到「\(columnName)」\(label) \(formatted)"
            return
        }
        let proj = TableWorkbenchProjector.project(
            rawSnapshot: snap,
            state: controller.activeWorkbenchState(for: tid),
            frozenHeader: false
        )
        let tolerance = max(1e-9, abs(value) * 1e-9)
        var firstMatch: (rowID: RowID, order: Int)?
        var matchCount = 0
        var dataOrder = 0
        for (idx, rowID) in proj.projectedSnapshot.orderedRowIDs.enumerated() {
            if proj.groupHeadersByRowIndex[idx] != nil { continue }
            dataOrder += 1
            let text = proj.projectedSnapshot.cell(rowID: rowID, columnID: columnID)?.displayText()
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let num = TableWorkbenchProjector.extractNumber(text), abs(num - value) <= tolerance {
                if firstMatch == nil { firstMatch = (rowID, dataOrder) }
                matchCount += 1
            }
        }
        guard let match = firstMatch else {
            controller.lastSyncNote = "未在当前筛选结果中找到「\(columnName)」\(label) \(formatted)"
            return
        }
        if tid == FocalMTableIdentifiers.primaryTableID {
            controller.selectSingleRow(match.rowID, columnID: columnID)
        } else {
            controller.sheetStates[tid]?.selectedRowID = match.rowID
            controller.sheetStates[tid]?.selectedColumnID = columnID
            controller.selectedRowID = match.rowID
            controller.selectedColumnID = columnID
        }
        let suffix = matchCount > 1 ? "，共 \(matchCount) 处匹配" : ""
        controller.lastSyncNote = "已定位「\(columnName)」\(label) \(formatted)（第 \(match.order) 行\(suffix)）"
    }

    @discardableResult
    static func applyColumnFilterRule(
        _ rule: TableFilterRule,
        tableID tid: String,
        controller: FocalMacMTableSessionController,
        clearMatchingGroupBy: Bool
    ) -> String {
        controller.mutateActiveWorkbenchState { state in
            if let idx = state.filterRules.firstIndex(where: { $0.columnID == rule.columnID }) {
                state.filterRules[idx] = rule
            } else {
                state.filterRules.append(rule)
            }
            if clearMatchingGroupBy && state.groupByColumnID == rule.columnID {
                state.groupByColumnID = nil
            }
            state.currentPage = 0
            state.viewMode = .grid
        }
        guard let snap = controller.snapshot(for: tid) else { return "" }
        let proj = TableWorkbenchProjector.project(
            rawSnapshot: snap,
            state: controller.activeWorkbenchState(for: tid),
            frozenHeader: false
        )
        return "（命中 \(proj.matchedDataRows) 条）"
    }
}
#endif
