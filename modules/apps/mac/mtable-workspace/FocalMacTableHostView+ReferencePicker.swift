#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface

@MainActor
extension FocalMacTableHostView.Coordinator {
    var currentTableIDForPopover: String {
        if sheetTab == .contacts { return FocalMTableIdentifiers.contactsTableID }
        return controller.activeTableID
    }

    /// Presents `MTableMacWorkbench`'s generic `WorkspaceReferencePickerPopover`
    /// for any table's `.reference` column, including unbound config, writeback, and jump.
    func presentGenericReferencePicker(
        rowID: RowID,
        column: ColumnDefinition,
        initialRaw: String,
        screenFrame: CGRect
    ) {
        dismissActiveFieldPopover()
        let sourceTableID = currentTableIDForPopover
        let currentTarget = resolveCurrentReferenceTarget(
            initialRaw: initialRaw,
            fallbackTableID: column.referenceTargetTableID
        )
        let anchorRect = CGRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: max(24, screenFrame.width),
            height: max(20, screenFrame.height)
        )
        let ctx = ReferenceCellPickerContext(
            rowID: rowID,
            columnID: column.id,
            columnName: column.name,
            targetTableID: column.referenceTargetTableID,
            titleColumnID: column.referenceTitleColumnID,
            currentTarget: currentTarget,
            anchorRect: anchorRect,
            anchorView: surfaceView
        )
        guard let targetTableID = ctx.targetTableID, !targetTableID.isEmpty else {
            activeFieldPopover = WorkspaceReferencePickerPopover.present(
                context: ctx,
                state: .unbound,
                palette: surfaceView.palette
            ) { [weak self] decision in
                self?.handleGenericReferenceDecision(decision, context: ctx, sourceTableID: sourceTableID, column: column)
            }
            return
        }
        let state: ReferencePickerContentState
        do {
            let targets = try controller.graphIndexService.availableReferenceTargets(
                in: targetTableID,
                titleColumnID: ctx.titleColumnID
            )
            state = .targets(targets)
        } catch {
            state = .unavailable(message: "无法读取目标表「\(targetTableID)」：\(error.localizedDescription)")
        }
        activeFieldPopover = WorkspaceReferencePickerPopover.present(
            context: ctx,
            state: state,
            palette: surfaceView.palette
        ) { [weak self] decision in
            self?.handleGenericReferenceDecision(decision, context: ctx, sourceTableID: sourceTableID, column: column)
        }
    }

    func handleGenericReferenceDecision(
        _ decision: ReferencePickerSelection,
        context: ReferenceCellPickerContext,
        sourceTableID: String,
        column: ColumnDefinition
    ) {
        activeFieldPopover = nil
        switch decision {
        case .selected(let target):
            guard let encoded = ReferenceTargetCodec.encodeCanonical(target) else { return }
            Task { [weak self] in
                guard let self else { return }
                await self.controller.setTableCellValue(
                    tableID: sourceTableID,
                    rowID: context.rowID,
                    columnID: context.columnID,
                    value: encoded
                )
                self.controller.syncGraphIndexTable(sourceTableID)
            }
        case .cleared:
            Task { [weak self] in
                guard let self else { return }
                await self.controller.setTableCellValue(
                    tableID: sourceTableID,
                    rowID: context.rowID,
                    columnID: context.columnID,
                    value: nil
                )
                self.controller.syncGraphIndexTable(sourceTableID)
            }
        case .navigateTo(let target):
            let resolvedTableID = FocalMacGraphIndexService.tableID(from: target)
            let targetTableID = resolvedTableID.isEmpty ? context.targetTableID : resolvedTableID
            guard let targetTableID, !targetTableID.isEmpty else { return }
            controller.jumpToSheet(
                tableID: targetTableID,
                rowID: target.objectID.isEmpty ? nil : RowID(target.objectID),
                fromColumnID: context.columnID
            )
        case .openInspector:
            if !controller.sheets.isEmpty {
                presentReferenceColumnConfigDialog(tableID: sourceTableID, column: column)
            } else {
                controller.isInspectorPresented = true
            }
        case .cancelled:
            break
        }
    }

    private func resolveCurrentReferenceTarget(initialRaw: String, fallbackTableID: String?) -> ReferenceTarget? {
        if let decoded = ReferenceTargetCodec.decode(from: initialRaw) {
            if let liveTitle = controller.resolveReferenceTitle(for: decoded), !liveTitle.isEmpty, liveTitle != decoded.fallbackTitle {
                return ReferenceTarget(
                    providerID: decoded.providerID,
                    workspaceID: decoded.workspaceID,
                    objectType: decoded.objectType,
                    objectID: decoded.objectID,
                    fallbackTitle: liveTitle
                )
            }
            return decoded
        }
        let trimmed = initialRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let tableID = fallbackTableID, !tableID.isEmpty else { return nil }
        let workspaceID = controller.activePackageURL?.lastPathComponent ?? ""
        let liveTitle = controller.graphIndexService.resolveTitle(tableID: tableID, rowID: RowID(trimmed)) ?? trimmed
        return ReferenceTarget(
            providerID: "mtable.package",
            workspaceID: workspaceID,
            objectType: "table:\(tableID)",
            objectID: trimmed,
            fallbackTitle: liveTitle
        )
    }

    private func presentReferenceColumnConfigDialog(tableID: String, column: ColumnDefinition) {
        let dialog = ReferenceColumnConfigDialog(
            sheets: controller.sheets,
            initialTargetTableID: column.referenceTargetTableID,
            initialTitleColumnID: column.referenceTitleColumnID
        )
        guard let result = dialog.runModal(columnName: column.name) else { return }
        Task { [weak self] in
            await self?.controller.configureReferenceColumn(
                tableID: tableID,
                columnID: column.id,
                targetTableID: result.targetTableID,
                titleColumnID: result.titleColumnID
            )
        }
    }
}

@MainActor
private final class ReferenceColumnConfigDialog: NSObject {
    struct Result {
        let targetTableID: String?
        let titleColumnID: ColumnID?
    }

    private let sheets: [FocalSheetDescriptor]
    private let tablePopup = NSPopUpButton()
    private let titlePopup = NSPopUpButton()
    private var initialTitleColumnID: ColumnID?

    init(sheets: [FocalSheetDescriptor], initialTargetTableID: String?, initialTitleColumnID: ColumnID?) {
        self.sheets = sheets
        self.initialTitleColumnID = initialTitleColumnID
        super.init()
        tablePopup.addItem(withTitle: "未绑定目标表")
        tablePopup.lastItem?.representedObject = ""
        for sheet in sheets {
            tablePopup.addItem(withTitle: "\(sheet.title) (\(sheet.id))")
            tablePopup.lastItem?.representedObject = sheet.id
            if sheet.id == initialTargetTableID { tablePopup.select(tablePopup.lastItem) }
        }
        tablePopup.target = self
        tablePopup.action = #selector(targetTableChanged)
        reloadTitleColumns()
    }

    @objc private func targetTableChanged() {
        initialTitleColumnID = nil
        reloadTitleColumns()
    }

    private func reloadTitleColumns() {
        titlePopup.removeAllItems()
        titlePopup.addItem(withTitle: "默认主列")
        titlePopup.lastItem?.representedObject = ""
        guard let selectedID = tablePopup.selectedItem?.representedObject as? String,
              let sheet = sheets.first(where: { $0.id == selectedID }) else { return }
        for col in sheet.columnsSummary ?? [] {
            titlePopup.addItem(withTitle: "\(col.name) (\(col.id.rawValue))")
            titlePopup.lastItem?.representedObject = col.id.rawValue
            if col.id == initialTitleColumnID { titlePopup.select(titlePopup.lastItem) }
        }
    }

    func runModal(columnName: String) -> Result? {
        let alert = NSAlert()
        alert.messageText = "配置关联字段 · \(columnName)"
        alert.informativeText = "选择该关联列指向的目标数据表与显示标题字段。"
        let stack = NSStackView(views: [
            makeRow(label: "目标表", control: tablePopup),
            makeRow(label: "标题列", control: titlePopup)
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        alert.accessoryView = stack
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let rawTable = (tablePopup.selectedItem?.representedObject as? String) ?? ""
        let rawTitle = (titlePopup.selectedItem?.representedObject as? String) ?? ""
        return Result(
            targetTableID: rawTable.isEmpty ? nil : rawTable,
            titleColumnID: rawTitle.isEmpty ? nil : ColumnID(rawTitle)
        )
    }

    private func makeRow(label: String, control: NSView) -> NSStackView {
        let lbl = NSTextField(labelWithString: label)
        lbl.widthAnchor.constraint(equalToConstant: 56).isActive = true
        control.widthAnchor.constraint(equalToConstant: 248).isActive = true
        let row = NSStackView(views: [lbl, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        return row
    }
}
#endif
