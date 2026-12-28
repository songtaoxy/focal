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

/// Pure action & formatting helpers bridging `WorkspaceMultiViewCanvas` callbacks
/// to `FocalMacMTableSessionController` persistence (also exercised directly by CLT tests).
enum FocalMacMultiViewActionBridge {
    private static let emptyLaneSentinels: Set<String> = ["", "__EMPTY__", "__NULL__", "__UNGROUPED__", "(未分组)", "未分组"]

    static func formatDate(_ parts: TemporalDateParts) -> String {
        String(format: "%04d-%02d-%02d", parts.year, parts.month, parts.day)
    }

    static func shiftedDateString(raw: String, deltaDays: Int) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let prefix = String(trimmed.prefix(10))
        let suffix = String(trimmed.dropFirst(10))
        let pieces = prefix.split(separator: "-")
        guard pieces.count == 3,
              let year = Int(pieces[0]),
              let month = Int(pieces[1]),
              let day = Int(pieces[2]),
              let parsed = TemporalDateParts(year: year, month: month, day: day) else {
            return nil
        }
        return formatDate(parsed.addingDays(deltaDays)) + suffix
    }

    static func resolveKanbanTargetValue(laneKey: String, lanes: [KanbanLane]) -> String? {
        if let lane = lanes.first(where: { $0.key == laneKey }) {
            return lane.rawValue
        }
        let trimmed = laneKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return emptyLaneSentinels.contains(trimmed) ? nil : trimmed
    }

    static func makeNewRowCells(
        tableID: String,
        schema: TableSchema,
        title: String,
        extraCells: [ColumnID: String?]
    ) -> [ColumnID: String?] {
        var cells = extraCells
        let primaryColID = schema.columns.first(where: \.isPrimary)?.id
            ?? (tableID == FocalMTableIdentifiers.primaryTableID ? FocalMTableColumns.title : FocalSheetCatalogDefaults.primaryTitleColumnID)
        if cells[primaryColID] == nil {
            cells[primaryColID] = title
        }
        return cells
    }

    @MainActor
    static func openRecord(rowID: RowID, tableID: String, controller: FocalMacMTableSessionController) {
        if tableID == FocalMTableIdentifiers.primaryTableID {
            controller.selectSingleRow(rowID, columnID: controller.selectedColumnID)
        } else {
            controller.sheetStates[tableID]?.selectedRowID = rowID
            controller.selectedRowID = rowID
        }
        controller.isInspectorPresented = true
    }

    static func resolveSurfaceThemeID(colorScheme: ColorScheme, themePreset: FocalThemePreset) -> SurfaceThemeID {
        colorScheme == .dark ? .yemo : (themePreset == .bingwu ? .bingwu : .baici)
    }
}

/// Compact 1-click capsule switching `WorkspaceActiveViewMode` (grid/board/gallery/calendar/chart).
struct FocalMacViewModeSwitcherCapsule: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let activeMode = controller.activeWorkbenchState(for: controller.activeTableID).viewMode
        HStack(spacing: 2) {
            ForEach(WorkspaceActiveViewMode.allCases) { item in
                let isActive = (activeMode == item)
                Button {
                    controller.mutateActiveWorkbenchState { $0.viewMode = item }
                } label: {
                    Image(systemName: item.symbolName)
                        .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                        .frame(width: 22, height: 18)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isActive ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help("切换到\(item.rawValue)视图")
            }
        }
        .padding(2)
        .background(
            Capsule(style: .continuous)
                .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        )
    }
}

/// Lightweight inspector summary when opening a card belonging to a non-tasks sheet.
struct FocalMacGenericRecordSummaryView: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    let tableID: String
    let rowID: RowID
    var onClose: (() -> Void)?

    var body: some View {
        let schema = controller.currentTableSchema(for: tableID)
        let row = controller.rows(for: tableID).first(where: { $0.id == rowID })
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(controller.tableTitle(for: tableID))
                    .font(FocalTypography.caption.weight(.semibold))
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Button("完成") { onClose?() }
                    .buttonStyle(.plain)
                    .font(FocalTypography.caption)
            }
            Divider()
            if let row {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(schema.columns, id: \.id) { col in
                            let val = (row.rawCells[col.id] ?? nil) ?? ""
                            VStack(alignment: .leading, spacing: 2) {
                                Text(col.name)
                                    .font(FocalTypography.caption)
                                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                                Text(val.isEmpty ? "—" : val)
                                    .font(FocalTypography.body)
                                    .textSelection(.enabled)
                            }
                            Divider()
                        }
                    }
                }
            } else {
                Text("未找到记录：\(rowID.rawValue)")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }
            Spacer()
        }
        .padding(14)
    }
}
#endif
