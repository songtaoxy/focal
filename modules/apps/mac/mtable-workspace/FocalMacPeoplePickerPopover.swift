#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableSurface

/// AppKit people picker popover for task single-select (`owner`/`reporter`/`reviewer`)
/// and multi-select (`members`/`watchers`) columns backed by `tbl_contacts`.
@MainActor
final class FocalMacPeoplePickerPopover: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let columnTitle: String
    private let isMultiSelect: Bool
    private var allContacts: [FocalContactPickerItem]
    private var filtered: [FocalContactPickerItem]
    private var selectedTokens: [String]
    private let palette: SurfacePalette
    private let onCommit: (String?) -> Void
    private let onCreateAndSelect: (String) async -> FocalContactPickerItem?
    private let onJumpToContact: (RowID?, String?) -> Void
    private let onManageContacts: () -> Void
    private let onDismiss: () -> Void

    private let searchField = NSSearchField()
    private let chipsStack = NSStackView()
    private let tableView = NSTableView()
    private let countLabel = NSTextField(labelWithString: "")
    private let createBar = NSStackView()
    private let createNameField = NSTextField()

    init(
        columnTitle: String, isMultiSelect: Bool, contacts: [FocalContactPickerItem], initialRaw: String,
        palette: SurfacePalette, onCommit: @escaping (String?) -> Void,
        onCreateAndSelect: @escaping (String) async -> FocalContactPickerItem?,
        onJumpToContact: @escaping (RowID?, String?) -> Void,
        onManageContacts: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.columnTitle = columnTitle; self.isMultiSelect = isMultiSelect
        self.allContacts = contacts; self.filtered = contacts
        self.selectedTokens = FocalContactPickerItem.parseTokens(raw: initialRaw, isMultiSelect: isMultiSelect)
        self.palette = palette; self.onCommit = onCommit
        self.onCreateAndSelect = onCreateAndSelect; self.onJumpToContact = onJumpToContact
        self.onManageContacts = onManageContacts; self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let width: CGFloat = 360
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 390))
        self.view = root

        let title = NSTextField(labelWithString: isMultiSelect ? "选择\(columnTitle)（可多选）" : "选择\(columnTitle)")
        title.font = .systemFont(ofSize: 13, weight: .semibold); title.textColor = palette.primaryText.nsColor
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); countLabel.textColor = .secondaryLabelColor
        let header = NSStackView(views: [title, NSView(), countLabel])

        searchField.placeholderString = "按姓名、别名、部门、手机、邮箱筛选…"
        searchField.delegate = self; searchField.sendsSearchStringImmediately = true

        chipsStack.orientation = .horizontal; chipsStack.spacing = 6; chipsStack.alignment = .centerY
        let chipsScroll = NSScrollView()
        chipsScroll.hasHorizontalScroller = false; chipsScroll.drawsBackground = false; chipsScroll.documentView = chipsStack
        chipsScroll.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("contact_item"))
        col.width = width - 26; tableView.addTableColumn(col)
        tableView.headerView = nil; tableView.rowHeight = 40; tableView.backgroundColor = .clear
        tableView.dataSource = self; tableView.delegate = self; tableView.target = self; tableView.action = #selector(rowClicked)
        let listScroll = NSScrollView()
        listScroll.hasVerticalScroller = true; listScroll.drawsBackground = false; listScroll.borderType = .bezelBorder
        listScroll.documentView = tableView; listScroll.heightAnchor.constraint(equalToConstant: 196).isActive = true

        createNameField.placeholderString = "输入新人员姓名"
        let saveNewBtn = NSButton(title: "创建并选中", target: self, action: #selector(confirmCreateTapped))
        saveNewBtn.bezelStyle = .rounded
        createBar.orientation = .horizontal; createBar.spacing = 6
        createBar.setViews([createNameField, saveNewBtn], in: .leading); createBar.isHidden = true

        let createToggleBtn = makeInlineButton("+ 新建人员并选中", action: #selector(toggleCreateTapped))
        let manageBtn = makeInlineButton("管理通讯录 ↗", action: #selector(manageTapped))
        let actionRow = NSStackView(views: [createToggleBtn, NSView(), manageBtn])

        var footerViews: [NSView] = [
            NSButton(title: "清空", target: self, action: #selector(clearTapped)), NSView(),
            NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        ]
        if isMultiSelect {
            let applyBtn = NSButton(title: "应用", target: self, action: #selector(applyMultiTapped))
            applyBtn.bezelStyle = .rounded; applyBtn.keyEquivalent = "\r"; footerViews.append(applyBtn)
        }
        let footer = NSStackView(views: footerViews); footer.spacing = 6

        let stack = NSStackView(views: [header, searchField, chipsScroll, listScroll, createBar, actionRow, footer])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8; stack.translatesAutoresizingMaskIntoConstraints = false
        stack.arrangedSubviews.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
        rebuildChips(); refreshCount()
    }

    private func makeInlineButton(_ title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .inline; btn.isBordered = false; btn.contentTintColor = .controlAccentColor
        return btn
    }

    override func viewDidAppear() { super.viewDidAppear(); view.window?.makeFirstResponder(searchField) }

    func controlTextDidChange(_ obj: Notification) {
        filtered = allContacts.filter { $0.matches(query: searchField.stringValue) }
        tableView.reloadData(); refreshCount()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { onDismiss(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if isMultiSelect { applyMultiTapped() } else if let first = filtered.first { commitSingle(first) }
            return true
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < filtered.count else { return nil }
        let item = filtered[row], selected = isItemSelected(item), cell = NSView()
        let sym = isMultiSelect ? (selected ? "checkmark.square.fill" : "square") : (selected ? "checkmark.circle.fill" : "person.circle")
        let icon = NSImageView(image: NSImage(systemSymbolName: sym, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = selected ? .controlAccentColor : .secondaryLabelColor
        let nameLbl = NSTextField(labelWithString: item.displayName)
        nameLbl.font = .systemFont(ofSize: 12.5, weight: selected ? .semibold : .regular)
        nameLbl.textColor = item.isActive ? palette.primaryText.nsColor : .secondaryLabelColor
        let subLbl = NSTextField(labelWithString: item.subtitle.isEmpty ? item.uid : item.subtitle)
        subLbl.font = .systemFont(ofSize: 10.5); subLbl.textColor = .secondaryLabelColor; subLbl.lineBreakMode = .byTruncatingTail
        let textCol = NSStackView(views: [nameLbl, subLbl])
        textCol.orientation = .vertical; textCol.alignment = .leading; textCol.spacing = 1
        let rowStack = NSStackView(views: [icon, textCol])
        rowStack.orientation = .horizontal; rowStack.alignment = .centerY; rowStack.spacing = 8; rowStack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            rowStack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            rowStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func rebuildChips() {
        chipsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !selectedTokens.isEmpty else {
            let empty = NSTextField(labelWithString: "未选中人员")
            empty.font = .systemFont(ofSize: 11); empty.textColor = .tertiaryLabelColor
            chipsStack.addArrangedSubview(empty); chipsStack.frame = NSRect(x: 0, y: 0, width: 120, height: 24); return
        }
        var totalWidth: CGFloat = 0
        for (idx, token) in selectedTokens.enumerated() {
            let name = FocalContactPickerItem.match(token: token, in: allContacts)?.displayName ?? FocalContactReferenceCodec.displayName(from: token)
            let pill = NSStackView()
            pill.orientation = .horizontal; pill.spacing = 3; pill.edgeInsets = NSEdgeInsets(top: 2, left: 7, bottom: 2, right: 6)
            pill.wantsLayer = true; pill.layer?.cornerRadius = 10; pill.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            let lbl = NSTextField(labelWithString: name); lbl.font = .systemFont(ofSize: 11, weight: .medium)
            let jumpBtn = makeInlineButton("查看 ↗", action: #selector(chipJumpTapped(_:)))
            jumpBtn.tag = idx; jumpBtn.font = .systemFont(ofSize: 10, weight: .semibold)
            pill.addArrangedSubview(lbl); pill.addArrangedSubview(jumpBtn)
            if isMultiSelect {
                let rmBtn = makeInlineButton("×", action: #selector(chipRemoveTapped(_:))); rmBtn.tag = idx; rmBtn.contentTintColor = .secondaryLabelColor
                pill.addArrangedSubview(rmBtn)
            }
            chipsStack.addArrangedSubview(pill); totalWidth += max(96, CGFloat(name.count * 12 + 64))
        }
        chipsStack.frame = NSRect(x: 0, y: 0, width: totalWidth, height: 24)
    }

    private func isItemSelected(_ item: FocalContactPickerItem) -> Bool {
        selectedTokens.contains { FocalContactPickerItem.match(token: $0, in: allContacts)?.rowID == item.rowID || $0 == item.displayName }
    }

    private func refreshCount() { countLabel.stringValue = isMultiSelect ? "已选 \(selectedTokens.count) · \(filtered.count) 人" : "\(filtered.count) 人" }
    private func commitSingle(_ item: FocalContactPickerItem) {
        onCommit(FocalContactReferenceCodec.encode(FocalContactReferenceCodec.makeTarget(rowID: item.rowID, name: item.displayName)))
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < filtered.count else { return }
        let item = filtered[row]
        if isMultiSelect {
            if let idx = selectedTokens.firstIndex(where: { FocalContactPickerItem.match(token: $0, in: allContacts)?.rowID == item.rowID || $0 == item.displayName }) {
                selectedTokens.remove(at: idx)
            } else { selectedTokens.append(item.displayName) }
            tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            rebuildChips(); refreshCount()
        } else { commitSingle(item) }
    }

    @objc private func chipJumpTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < selectedTokens.count else { return }
        let token = selectedTokens[sender.tag]
        onJumpToContact(FocalContactPickerItem.match(token: token, in: allContacts)?.rowID, token)
    }

    @objc private func chipRemoveTapped(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < selectedTokens.count else { return }
        selectedTokens.remove(at: sender.tag); tableView.reloadData(); rebuildChips(); refreshCount()
    }

    @objc private func toggleCreateTapped() {
        createBar.isHidden.toggle()
        if !createBar.isHidden {
            createNameField.stringValue = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            view.window?.makeFirstResponder(createNameField)
        }
    }

    @objc private func confirmCreateTapped() {
        let name = createNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task { [weak self] in
            guard let self, let created = await self.onCreateAndSelect(name) else { return }
            self.allContacts.append(created)
            self.filtered = self.allContacts.filter { $0.matches(query: self.searchField.stringValue) }
            if self.isMultiSelect {
                if !self.isItemSelected(created) { self.selectedTokens.append(created.displayName) }
                self.createBar.isHidden = true; self.createNameField.stringValue = ""
                self.tableView.reloadData(); self.rebuildChips(); self.refreshCount()
            } else { self.commitSingle(created) }
        }
    }

    @objc private func manageTapped() { onDismiss(); onManageContacts() }
    @objc private func clearTapped() {
        if isMultiSelect { selectedTokens.removeAll(); tableView.reloadData(); rebuildChips(); refreshCount() } else { onCommit(nil) }
    }
    @objc private func applyMultiTapped() {
        let encoded = FocalContactPickerItem.encodeSelection(tokens: selectedTokens, isMultiSelect: true, items: allContacts)
        onCommit(encoded.isEmpty ? nil : encoded)
    }
    @objc private func cancelTapped() { onDismiss() }
}
#endif
