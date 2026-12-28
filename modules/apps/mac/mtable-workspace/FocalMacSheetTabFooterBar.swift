#if os(macOS)
import FocalDesign
import FocalVaultBridge
import MTableKernel
import SwiftUI

/// Prominent top-toolbar capsule allowing one-click return to the source table and record (`⌘[`).
struct FocalMacReturnTaskCapsule: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let target = controller.currentReturnTarget {
            Button { controller.returnToPreviousSheet() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward").font(FocalTypography.caption.weight(.semibold))
                    Text("返回\(target.tableTitle)：\(target.rowTitle)")
                        .font(FocalTypography.caption.weight(.semibold))
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 210, alignment: .leading)
                }
                .foregroundStyle(FocalColorPalette.accent.color)
                .padding(.horizontal, 9).padding(.vertical, 3.5)
                .background(Capsule(style: .continuous).fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.24 : 0.14)))
                .overlay(Capsule(style: .continuous).strokeBorder(FocalColorPalette.accent.color.opacity(0.35), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            .help("返回 \(target.tableTitle)：\(target.rowTitle) (⌘[)")
        }
    }
}

/// Unified bottom status bar rendering all dynamic sheets from `focal.mtable/tables.json`,
/// supporting create / rename / delete (primary protected) / switch, plus sheet-specific metrics.
struct FocalMacSheetTabFooterBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    var baselineStatusNote: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var isNewContactOpen = false
    @State private var isNewGenericRowOpen = false
    @State private var deleteTarget: FocalSheetDescriptor?

    private var displayedSheets: [FocalSheetDescriptor] {
        if !controller.sheets.isEmpty { return controller.sheets }
        return [
            FocalSheetDescriptor(entry: PackageTableEntry(
                id: FocalMTableIdentifiers.primaryTableID, title: "任务", datasetID: FocalMTableIdentifiers.tasksDatasetID,
                order: 0, isPrimary: true, relativePath: nil, updatedAtISO: ""
            )),
            FocalSheetDescriptor(entry: PackageTableEntry(
                id: FocalMTableIdentifiers.contactsTableID, title: "通讯录", datasetID: FocalMTableIdentifiers.contactsDatasetID,
                order: 1, isPrimary: false, relativePath: nil, updatedAtISO: ""
            ))
        ]
    }

    private var activeSheet: FocalSheetDescriptor? {
        displayedSheets.first(where: { $0.id == controller.activeTableID }) ?? displayedSheets.first
    }

    private var activeKind: FocalSheetKind {
        activeSheet?.kind ?? FocalSheetKind.resolve(tableID: controller.activeTableID)
    }

    private var canMutateCatalog: Bool { controller.activeVaultRootURL != nil && !controller.sheets.isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            tabSwitcherBar
            Divider().frame(height: 14)
            metricsSection
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .sheet(item: $deleteTarget) { target in
            FocalMacDeleteSheetConfirmSheet(controller: controller, sheet: target) { deleteTarget = nil }
        }
    }

    private var tabSwitcherBar: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(displayedSheets) { sheet in sheetTabButton(sheet) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)

            Divider().frame(height: 12).padding(.horizontal, 2)

            Button(action: presentCreate) {
                Image(systemName: "plus").font(FocalTypography.caption.weight(.semibold))
                    .foregroundStyle(canMutateCatalog ? FocalColorPalette.secondaryText.color : FocalColorPalette.tertiaryText.color)
                    .frame(width: 22, height: 18)
            }
            .buttonStyle(.plain).disabled(!canMutateCatalog)
            .help(canMutateCatalog ? "新建工作表" : "请先打开工作区")

            if let sheet = activeSheet, canMutateCatalog {
                Menu {
                    Button { presentRename(sheet) } label: { Label("重命名『\(sheet.title)』…", systemImage: "pencil") }
                    Divider()
                    Button(role: .destructive) { deleteTarget = sheet } label: {
                        Label(sheet.isPrimary ? "删除（主表受保护）" : "删除『\(sheet.title)』…", systemImage: "trash")
                    }
                    .disabled(sheet.isPrimary)
                } label: {
                    Image(systemName: "ellipsis").font(FocalTypography.caption.weight(.semibold))
                        .foregroundStyle(FocalColorPalette.secondaryText.color).frame(width: 22, height: 18)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("管理当前工作表（重命名 / 删除）")
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme)))
    }

    private func sheetTabButton(_ sheet: FocalSheetDescriptor) -> some View {
        let isActive = (controller.activeTableID == sheet.id)
        return Button { controller.switchSheet(to: sheet.id) } label: {
            Label(sheet.title, systemImage: sheet.iconName)
                .font(isActive ? FocalTypography.caption.weight(.semibold) : FocalTypography.caption)
                .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 2.5)
                .background(Capsule(style: .continuous).fill(isActive ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.clear))
        }
        .buttonStyle(.plain)
        .help("切换到『\(sheet.title)』工作表")
        .contextMenu {
            Button { presentRename(sheet) } label: { Label("重命名…", systemImage: "pencil") }.disabled(!canMutateCatalog)
            Divider()
            Button(role: .destructive) { deleteTarget = sheet } label: {
                Label(sheet.isPrimary ? "删除工作表（主表受保护）" : "删除工作表…", systemImage: "trash")
            }
            .disabled(!canMutateCatalog || sheet.isPrimary)
        }
    }

    private func presentCreate() {
        FocalMacSheetDialogPresenter.presentCreateSheet(colorScheme: colorScheme) { request in
            let schema = TableSchema(columns: request.columns)
            Task { _ = await controller.createSheet(title: request.title, schema: schema, rows: [], switchToNew: true) }
        }
    }

    private func presentRename(_ sheet: FocalSheetDescriptor) {
        FocalMacSheetDialogPresenter.presentRenameSheet(sheet: sheet, colorScheme: colorScheme) { newTitle in
            Task { _ = await controller.renameSheet(tableID: sheet.id, to: newTitle) }
        }
    }

    @ViewBuilder
    private var metricsSection: some View {
        switch activeKind {
        case .tasks: tasksMetricsSection
        case .contacts: contactsMetricsSection
        case .generic:
            if let sheet = activeSheet { genericMetricsSection(sheet: sheet) }
        }
    }

    @ViewBuilder
    private var tasksMetricsSection: some View {
        let s = controller.summary
        let ratio = max(0, min(1, s.weightedProgress / 100.0))
        metricBadge("总计", "\(s.totalCount)", FocalColorPalette.secondaryText.color)
        metricBadge("完成", "\(s.doneCount)", FocalColorPalette.accent.color)
        metricBadge("进行中", "\(s.inProgressCount)", .blue)
        if s.blockedCount > 0 { metricBadge("阻塞", "\(s.blockedCount)", FocalColorPalette.statusBlocked.color) }
        if s.collapsedCount > 0 { metricBadge("已折叠", "\(s.collapsedCount)", FocalColorPalette.tertiaryText.color) }
        syncStatusText
        Spacer()
        HStack(spacing: 8) {
            Text("加权进度").font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous).fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme))
                    Capsule(style: .continuous).fill(FocalColorPalette.accent.color).frame(width: max(0, geo.size.width * ratio))
                }
            }
            .frame(width: 110, height: 6)
            Text(String(format: "%.0f%%", s.weightedProgress))
                .font(FocalTypography.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(FocalColorPalette.primaryText.color).frame(minWidth: 34, alignment: .trailing)
        }
        columnCountText(controller.mode.visibleColumnIDs.count)
    }

    @ViewBuilder
    private var contactsMetricsSection: some View {
        let total = controller.contactsList.count
        let active = controller.activeContactsCount
        metricBadge("共", "\(total) 人", FocalColorPalette.secondaryText.color)
        if active != total { metricBadge("启用", "\(active)", FocalColorPalette.accent.color) }
        syncStatusText
        Spacer()
        Button { isNewContactOpen = true } label: {
            Label("新建人员", systemImage: "plus").font(FocalTypography.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent).controlSize(.small).disabled(controller.activeVaultRootURL == nil)
        .help(controller.activeVaultRootURL == nil ? "请先打开工作区" : "在通讯录子表中新增人员")
        .popover(isPresented: $isNewContactOpen, arrowEdge: .top) {
            FocalMacNewContactPopover(controller: controller, isPresented: $isNewContactOpen)
        }
        columnCountText(FocalMTableSchemaBootstrap.contactsSchema.columns.count)
    }

    @ViewBuilder
    private func genericMetricsSection(sheet: FocalSheetDescriptor) -> some View {
        let state = controller.sheetState(for: sheet.id)
        metricBadge("共", "\(state?.rowCount ?? sheet.rowCount ?? 0) 条", FocalColorPalette.secondaryText.color)
        if sheet.isSyncedTab { metricBadge("同步", "外部", .blue) }
        syncStatusText
        Spacer()
        Button { isNewGenericRowOpen = true } label: {
            Label("新建记录", systemImage: "plus").font(FocalTypography.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent).controlSize(.small).disabled(controller.activeVaultRootURL == nil)
        .popover(isPresented: $isNewGenericRowOpen, arrowEdge: .top) {
            FocalMacQuickAddGenericRowPopover(controller: controller, sheet: sheet, isPresented: $isNewGenericRowOpen)
        }
        columnCountText(state?.schema.columns.count ?? sheet.columnCount ?? 0)
    }

    @ViewBuilder
    private var syncStatusText: some View {
        if controller.isSyncing {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("同步中…").font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            }
        } else if let note = controller.lastSyncNote ?? baselineStatusNote {
            Text(note).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
                .lineLimit(1).truncationMode(.tail)
        }
    }

    private func metricBadge(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
        }
    }

    private func columnCountText(_ count: Int) -> some View {
        Text("\(count) 列").font(FocalTypography.caption.monospacedDigit()).foregroundStyle(FocalColorPalette.tertiaryText.color)
    }
}
#endif
