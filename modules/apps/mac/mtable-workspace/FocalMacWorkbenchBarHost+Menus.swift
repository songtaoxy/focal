#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench
import UniformTypeIdentifiers

/// Popover menus, export helpers, and column/view prompts for `FocalMacWorkbenchBarHost`.
@MainActor
extension FocalMacWorkbenchBarHost.Coordinator {
    func showViewsMenu(anchor: NSView) {
        let tid = activeTableID
        controller.ensureWorkbenchLoaded(for: tid)
        let items = controller.workbenchController.viewSpaceItems(for: tid)
        let activeID = controller.workbenchController.activeViewID(for: tid)
        let menu = NSMenu(title: "视图")
        for item in items {
            let title = item.metadata.isBuiltin ? "\(item.name)（内置）" : item.name
            addMenuItem(to: menu, title: title, checked: item.id == activeID) { [weak self] in
                self?.controller.selectWorkbenchView(tableID: tid, viewID: item.id)
            }
        }
        menu.addItem(.separator())
        addMenuItem(to: menu, title: "保存为新视图…") { [weak self] in self?.promptCreateView() }
        addMenuItem(to: menu, title: "管理视图…") { [weak self] in self?.openViewsManagerSheet() }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showGroupMenu(anchor: NSView) {
        let tid = activeTableID
        let schema = controller.currentTableSchema(for: tid)
        let current = controller.activeWorkbenchState(for: tid).groupByColumnID
        let menu = NSMenu(title: "分组")
        addMenuItem(to: menu, title: "不分组", checked: current == nil) { [weak self] in
            self?.controller.mutateActiveWorkbenchState { $0.groupByColumnID = nil; $0.collapsedGroupKeys.removeAll() }
        }
        menu.addItem(.separator())
        for col in schema.columns where !col.isSystemColumn {
            addMenuItem(to: menu, title: col.name, checked: current == col.id) { [weak self] in
                self?.controller.mutateActiveWorkbenchState { $0.groupByColumnID = col.id; $0.collapsedGroupKeys.removeAll() }
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showSummaryMenu(anchor: NSView) {
        let tid = activeTableID
        let schema = controller.currentTableSchema(for: tid)
        let state = controller.activeWorkbenchState(for: tid)
        let menu = NSMenu(title: "列汇总")
        for col in schema.columns where !col.isSystemColumn {
            let sub = NSMenu(title: col.name)
            let cur = state.columnSummaries[col.id] ?? .none
            for mode in TableColumnSummaryMode.allCases {
                addMenuItem(to: sub, title: mode.rawValue, checked: cur == mode) { [weak self] in
                    self?.controller.mutateActiveWorkbenchState { $0.columnSummaries[col.id] = mode }
                }
            }
            let item = NSMenuItem(title: col.name, action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showStatusMenu(anchor: NSView) {
        let tid = activeTableID
        let schema = controller.currentTableSchema(for: tid)
        let state = controller.activeWorkbenchState(for: tid)
        let menu = NSMenu(title: "排序与状态")
        for col in schema.columns where !col.isSystemColumn {
            addMenuItem(to: menu, title: "按「\(col.name)」切换排序", checked: state.effectiveMultiSorts.contains { $0.columnID == col.id }) { [weak self] in
                self?.controller.mutateActiveWorkbenchState { $0.toggleHeaderSort(columnID: col.id, append: true) }
            }
        }
        menu.addItem(.separator())
        addMenuItem(to: menu, title: "清除全部筛选、排序与分组") { [weak self] in
            self?.controller.clearActiveWorkbenchQuery()
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showStyleMenu(anchor: NSView) {
        let cur = controller.activeWorkbenchState(for: activeTableID).tableStyle
        let menu = NSMenu(title: "表格风格")
        for style in TableVisualStyle.allCases {
            addMenuItem(to: menu, title: style.rawValue, checked: cur == style) { [weak self] in
                self?.controller.mutateActiveWorkbenchState { $0.tableStyle = style }
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showWidthMenu(anchor: NSView) {
        let cur = controller.activeWorkbenchState(for: activeTableID).widthMode
        let menu = NSMenu(title: "列宽模式")
        for mode in TableWidthMode.allCases {
            addMenuItem(to: menu, title: mode.rawValue, checked: cur == mode) { [weak self] in
                self?.controller.mutateActiveWorkbenchState { $0.widthMode = mode }
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showExportMenu(anchor: NSView) {
        let tid = activeTableID
        let menu = NSMenu(title: "导出")
        addMenuItem(to: menu, title: "导出 CSV…") { [weak self] in self?.exportDelimited(tableID: tid, delimiter: ",", ext: "csv") }
        addMenuItem(to: menu, title: "导出 TSV…") { [weak self] in self?.exportDelimited(tableID: tid, delimiter: "\t", ext: "tsv") }
        addMenuItem(to: menu, title: "复制 TSV 到剪贴板") { [weak self] in
            guard let self else { return }
            let text = self.controller.exportActiveTableDelimited(tableID: tid, delimiter: "\t")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self.controller.lastSyncNote = "已复制 TSV 到剪贴板"
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func showMoreMenu(anchor: NSView) {
        let tid = activeTableID
        let menu = NSMenu(title: "更多操作")
        addMenuItem(to: menu, title: "新增字段…") { [weak self] in self?.promptAddColumn() }
        addMenuItem(to: menu, title: "字段管理…") { [weak self] in self?.openFieldsSheet() }
        addMenuItem(to: menu, title: "视图管理…") { [weak self] in self?.openViewsManagerSheet() }
        menu.addItem(.separator())
        addMenuItem(to: menu, title: "删除自定义字段…") { [weak self] in self?.promptDeleteColumn(tableID: tid) }
        addMenuItem(to: menu, title: "清除查询状态") { [weak self] in self?.controller.clearActiveWorkbenchQuery() }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
    }

    func promptCreateView() {
        let alert = NSAlert()
        alert.messageText = "保存当前为新视图"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "输入视图名称…"
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        _ = controller.saveCustomViewFromCurrentState(tableID: activeTableID, name: name)
    }

    func promptAddColumn() {
        let tid = activeTableID
        let alert = NSAlert()
        alert.messageText = "新增字段"
        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        nameField.placeholderString = "字段名称"
        let typePopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        let types: [(String, FieldTypeID)] = [
            ("文本", .text), ("整数", .integer), ("小数", .decimal), ("百分比", .percent),
            ("复选框", .checkbox), ("日期", .date), ("单选", .singleSelect), ("多选", .multiSelect), ("关联", .reference),
        ]
        for (title, kind) in types {
            typePopup.addItem(withTitle: title)
            typePopup.lastItem?.representedObject = kind.rawName
        }
        let targetPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        for sheet in controller.sheets {
            targetPopup.addItem(withTitle: "关联目标：\(sheet.title)")
            targetPopup.lastItem?.representedObject = sheet.id
        }
        let stack = NSStackView(views: [nameField, typePopup, targetPopup])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 260, height: 88)
        alert.accessoryView = stack
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let rawType = typePopup.selectedItem?.representedObject as? String else { return }
        let typeID = FieldTypeID(rawName: rawType)
        let targetID = typeID == .reference ? (targetPopup.selectedItem?.representedObject as? String) : nil
        Task { [weak self] in
            _ = await self?.controller.addColumn(tableID: tid, name: name, typeID: typeID, targetTableID: targetID)
        }
    }

    private func promptDeleteColumn(tableID: String) {
        let cols = controller.currentTableSchema(for: tableID).columns.filter { !$0.isPrimary && !$0.isReadOnly }
        guard !cols.isEmpty else { controller.errorMessage = "没有可删除的自定义字段"; return }
        let alert = NSAlert()
        alert.messageText = "删除字段"
        alert.informativeText = "请选择要从当前表删除的字段："
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        for col in cols { popup.addItem(withTitle: col.name); popup.lastItem?.representedObject = col.id.rawValue }
        alert.accessoryView = popup
        alert.addButton(withTitle: "删除"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn, let rawID = popup.selectedItem?.representedObject as? String else { return }
        Task { [weak self] in _ = await self?.controller.deleteColumn(tableID: tableID, columnID: ColumnID(rawID)) }
    }

    private func exportDelimited(tableID: String, delimiter: String, ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(controller.tableTitle(for: tableID)).\(ext)"
        panel.allowedContentTypes = ext == "csv" ? [.commaSeparatedText] : [.tabSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let content = controller.exportActiveTableDelimited(tableID: tableID, delimiter: delimiter)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        controller.lastSyncNote = "已导出 \(url.lastPathComponent)"
    }

    private func addMenuItem(to menu: NSMenu, title: String, checked: Bool = false, action: @escaping () -> Void) {
        let mi = menu.addItem(withTitle: title, action: #selector(menuAction(_:)), keyEquivalent: "")
        mi.state = checked ? .on : .off
        mi.target = self
        mi.representedObject = MenuClosure(action)
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuClosure)?.run()
    }
}

private final class MenuClosure: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}
#endif
