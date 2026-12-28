#if os(macOS)
import AppKit
import FocalDesign
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench
import SwiftUI

/// `NSViewRepresentable` hosting `MTableMacWorkbench.WorkspaceMultiViewCanvas`
/// for board/gallery/calendar/chart views with write-back and inspector opening.
struct FocalMacMultiViewHost: NSViewRepresentable {
    @ObservedObject var controller: FocalMacMTableSessionController
    let tableID: String
    let snapshot: DatasetSnapshot
    let viewMode: WorkspaceActiveViewMode
    let groupByColumnID: ColumnID?
    let isLocked: Bool
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue

    private var themePreset: FocalThemePreset {
        FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller, tableID: tableID) }

    func makeNSView(context: Context) -> WorkspaceMultiViewCanvas {
        let canvas = WorkspaceMultiViewCanvas(frame: .zero)
        context.coordinator.bind(canvas: canvas)
        context.coordinator.sync(
            canvas: canvas,
            tableID: tableID,
            snapshot: snapshot,
            viewMode: viewMode,
            groupByColumnID: groupByColumnID,
            isLocked: isLocked,
            palette: .preset(FocalMacMultiViewActionBridge.resolveSurfaceThemeID(colorScheme: colorScheme, themePreset: themePreset))
        )
        return canvas
    }

    func updateNSView(_ nsView: WorkspaceMultiViewCanvas, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.tableID = tableID
        context.coordinator.sync(
            canvas: nsView,
            tableID: tableID,
            snapshot: snapshot,
            viewMode: viewMode,
            groupByColumnID: groupByColumnID,
            isLocked: isLocked,
            palette: .preset(FocalMacMultiViewActionBridge.resolveSurfaceThemeID(colorScheme: colorScheme, themePreset: themePreset))
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        var controller: FocalMacMTableSessionController
        var tableID: String
        weak var canvas: WorkspaceMultiViewCanvas?

        init(controller: FocalMacMTableSessionController, tableID: String) {
            self.controller = controller
            self.tableID = tableID
        }

        func bind(canvas: WorkspaceMultiViewCanvas) {
            self.canvas = canvas
            canvas.onOpenRecordDetail = { [weak self] rowID in
                guard let self else { return }
                FocalMacMultiViewActionBridge.openRecord(rowID: rowID, tableID: self.tableID, controller: self.controller)
            }
            canvas.onOpenCardDetail = { [weak self] rowID, _ in
                guard let self else { return }
                FocalMacMultiViewActionBridge.openRecord(rowID: rowID, tableID: self.tableID, controller: self.controller)
            }
            canvas.onKanbanGroupChanged = { [weak self] colID in
                self?.controller.mutateActiveWorkbenchState { $0.groupByColumnID = colID }
            }
            canvas.onMoveKanbanCard = { [weak self] rowID, _, dstLaneKey, colID in
                guard let self else { return }
                let lanes = self.canvas?.kanbanView.currentProjection?.lanes ?? []
                let nextValue = FocalMacMultiViewActionBridge.resolveKanbanTargetValue(laneKey: dstLaneKey, lanes: lanes)
                let tid = self.tableID
                Task { [weak self] in
                    guard let self else { return }
                    let ok = await self.controller.setTableCellValue(tableID: tid, rowID: rowID, columnID: colID, value: nextValue)
                    if ok { self.controller.lastSyncNote = "已更新看板分组字段" }
                }
            }
            canvas.onAddCardInLane = { [weak self] colID, rawVal in
                self?.insertQuickRecord(defaultTitle: "新卡片", extraCells: [colID: rawVal])
            }
            canvas.onAddGalleryCard = { [weak self] in
                self?.insertQuickRecord(defaultTitle: "新记录", extraCells: [:])
            }
            canvas.onMoveCalendarEvent = { [weak self] rowID, deltaDays, startCol, endCol in
                self?.shiftCalendarRecord(rowID: rowID, deltaDays: deltaDays, startCol: startCol, endCol: endCol)
            }
            canvas.onAddCalendarEvent = { [weak self] date, startCol, endCol in
                let formatted = FocalMacMultiViewActionBridge.formatDate(date)
                var extra: [ColumnID: String?] = [startCol: formatted]
                if let endCol, endCol != startCol { extra[endCol] = formatted }
                self?.insertQuickRecord(defaultTitle: "新日程", extraCells: extra)
            }
            canvas.onSelectChartBucket = { [weak self] colID, value, isEmpty in
                guard let self else { return }
                let tid = self.tableID
                let colName = self.controller.currentTableSchema(for: tid).column(id: colID)?.name ?? "当前列"
                let rule = isEmpty
                    ? TableFilterRule(columnID: colID, op: .isEmpty, value: "")
                    : TableFilterRule(columnID: colID, op: .equals, value: value)
                let matchedSuffix = FocalMacWorkbenchBarHost.Coordinator.applyColumnFilterRule(
                    rule, tableID: tid, controller: self.controller, clearMatchingGroupBy: true
                )
                let detail = isEmpty ? "为空" : "等于「\(value)」"
                self.controller.lastSyncNote = "已按「\(colName)」\(detail)筛选\(matchedSuffix)"
            }
            canvas.onStatusMessage = { [weak self] msg in
                self?.controller.lastSyncNote = msg
            }
        }

        func sync(
            canvas: WorkspaceMultiViewCanvas,
            tableID: String,
            snapshot: DatasetSnapshot,
            viewMode: WorkspaceActiveViewMode,
            groupByColumnID: ColumnID?,
            isLocked: Bool,
            palette: SurfacePalette
        ) {
            self.tableID = tableID
            canvas.update(
                snapshot: snapshot,
                mode: viewMode,
                groupByColumnID: groupByColumnID,
                frozenHeader: false,
                palette: palette,
                isLocked: isLocked
            )
        }

        private func insertQuickRecord(defaultTitle: String, extraCells: [ColumnID: String?]) {
            let tid = tableID
            let schema = controller.currentTableSchema(for: tid)
            let cells = FocalMacMultiViewActionBridge.makeNewRowCells(
                tableID: tid,
                schema: schema,
                title: tid == FocalMTableIdentifiers.primaryTableID ? "新任务" : defaultTitle,
                extraCells: extraCells
            )
            Task { [weak self] in
                guard let self, let newID = await self.controller.insertTableRow(tableID: tid, rawCells: cells) else { return }
                FocalMacMultiViewActionBridge.openRecord(rowID: newID, tableID: tid, controller: self.controller)
                self.controller.lastSyncNote = "已新建记录"
            }
        }

        private func shiftCalendarRecord(rowID: RowID, deltaDays: Int, startCol: ColumnID, endCol: ColumnID?) {
            let tid = tableID
            let startRaw = controller.rawValue(tableID: tid, rowID: rowID, columnID: startCol)
            guard let nextStart = FocalMacMultiViewActionBridge.shiftedDateString(raw: startRaw, deltaDays: deltaDays) else {
                controller.lastSyncNote = "无法识别日期格式，未移动日程"
                return
            }
            var updates: [ColumnID: String?] = [startCol: nextStart]
            if let endCol, endCol != startCol {
                let endRaw = controller.rawValue(tableID: tid, rowID: rowID, columnID: endCol)
                if let nextEnd = FocalMacMultiViewActionBridge.shiftedDateString(raw: endRaw, deltaDays: deltaDays) {
                    updates[endCol] = nextEnd
                }
            }
            Task { [weak self] in
                guard let self else { return }
                if tid == FocalMTableIdentifiers.primaryTableID {
                    await self.controller.applyUpdates(rowID: rowID, updates: updates)
                } else {
                    for (col, val) in updates {
                        _ = await self.controller.setTableCellValue(tableID: tid, rowID: rowID, columnID: col, value: val)
                    }
                }
                self.controller.lastSyncNote = "已调整日程（\(deltaDays > 0 ? "+\(deltaDays)" : "\(deltaDays)") 天）"
            }
        }
    }
}
#endif
