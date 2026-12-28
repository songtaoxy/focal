#if os(macOS)
import AppKit
import Foundation
import MTableKernel
import MTableSurface

/// Tree-indented single-select (`parent_id`) / multi-select (`depends_on`) reference picker popover.
@MainActor
final class FocalTaskReferencePickerPopover: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let isMultiSelect: Bool
    private let candidates: [FocalTaskReferencePickerModel.Candidate]
    private var filtered: [FocalTaskReferencePickerModel.Candidate]
    private var selectedIDs: Set<String>
    private var selectedOrder: [String]
    private let palette: SurfacePalette
    private let onCommitSingle: ((String?) -> Void)?
    private let onCommitMulti: (([String]) -> Void)?
    private let onDismiss: () -> Void
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let countLabel = NSTextField(labelWithString: "")

    init(
        isMultiSelect: Bool,
        candidates: [FocalTaskReferencePickerModel.Candidate],
        initialSelectedIDs: [String],
        palette: SurfacePalette,
        onCommitSingle: ((String?) -> Void)? = nil,
        onCommitMulti: (([String]) -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.isMultiSelect = isMultiSelect
        self.candidates = candidates
        self.filtered = candidates
        self.selectedOrder = FocalTaskReferencePickerModel.parseCommaIDs(initialSelectedIDs.joined(separator: ", "))
        self.selectedIDs = Set(self.selectedOrder)
        self.palette = palette
        self.onCommitSingle = onCommitSingle
        self.onCommitMulti = onCommitMulti
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let width: CGFloat = 340
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 340))
        root.wantsLayer = true
        self.view = root

        let header = NSStackView()
        header.orientation = .horizontal
        let title = NSTextField(labelWithString: isMultiSelect ? "选择前置依赖" : "选择父任务")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = palette.primaryText.nsColor
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        header.addArrangedSubview(title)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(countLabel)

        searchField.placeholderString = "按标题、唯一ID或编码检索…"
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ref_candidate"))
        col.width = width - 26
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 38
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.usesAutomaticRowHeights = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .bezelBorder
        scroll.documentView = tableView
        scroll.heightAnchor.constraint(equalToConstant: 210).isActive = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        [header, searchField].forEach {
            stack.addArrangedSubview($0)
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        if !isMultiSelect {
            let rootBtn = NSButton(title: "无父任务（设为顶层）", target: self, action: #selector(clearParentTapped))
            rootBtn.image = NSImage(systemSymbolName: "arrow.up.to.line", accessibilityDescription: nil)
            rootBtn.imagePosition = .imageLeading
            rootBtn.bezelStyle = .rounded
            rootBtn.alignment = .left
            stack.addArrangedSubview(rootBtn)
            rootBtn.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let footer = makeFooter()
        stack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
        ])
        refreshCount()
    }

    private func makeFooter() -> NSStackView {
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 6
        if isMultiSelect {
            let clearBtn = NSButton(title: "清空", target: self, action: #selector(clearMultiTapped))
            let cancelBtn = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
            let confirmBtn = NSButton(title: "确定", target: self, action: #selector(confirmMultiTapped))
            confirmBtn.bezelStyle = .rounded
            confirmBtn.keyEquivalent = "\r"
            [clearBtn, NSView(), cancelBtn, confirmBtn].forEach { footer.addArrangedSubview($0) }
        } else {
            let hint = NSTextField(labelWithString: "已自动排除当前任务及子孙节点（防环）")
            hint.font = .systemFont(ofSize: 10.5)
            hint.textColor = .secondaryLabelColor
            let cancelBtn = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
            [hint, NSView(), cancelBtn].forEach { footer.addArrangedSubview($0) }
        }
        return footer
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    func controlTextDidChange(_ obj: Notification) {
        filtered = FocalTaskReferencePickerModel.filter(candidates: candidates, query: searchField.stringValue)
        tableView.reloadData()
        refreshCount()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { onDismiss(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if isMultiSelect { confirmMultiTapped() }
            else if let first = filtered.first { onCommitSingle?(first.storageID) }
            return true
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < filtered.count else { return nil }
        let item = filtered[row]
        let isSelected = selectedIDs.contains(item.storageID) || selectedIDs.contains(item.rowID.rawValue) || (!item.uid.isEmpty && selectedIDs.contains(item.uid))
        let cell = NSView()
        let indent = CGFloat(min(item.depth, 6)) * 14
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = FocalTaskReferencePickerModel.statusColor(item.status).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true

        let titleLbl = NSTextField(labelWithString: item.displayTitle)
        titleLbl.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
        titleLbl.lineBreakMode = .byTruncatingTail
        let metaLbl = NSTextField(labelWithString: item.displayMeta)
        metaLbl.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        metaLbl.textColor = .secondaryLabelColor
        metaLbl.lineBreakMode = .byTruncatingMiddle

        let textStack = NSStackView(views: [titleLbl, metaLbl])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1

        let marker = NSImageView()
        let symbol = isMultiSelect ? (isSelected ? "checkmark.square.fill" : "square") : (isSelected ? "checkmark" : "")
        marker.image = symbol.isEmpty ? nil : NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        marker.contentTintColor = isSelected ? .controlAccentColor : .tertiaryLabelColor
        marker.widthAnchor.constraint(equalToConstant: 14).isActive = true

        let rowStack = NSStackView(views: [dot, textStack, NSView(), marker])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 6
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6 + indent),
            rowStack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            rowStack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func refreshCount() {
        countLabel.stringValue = isMultiSelect ? "已选 \(selectedOrder.count) · \(filtered.count) 项" : "\(filtered.count) 项"
    }

    @objc private func rowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < filtered.count else { return }
        let item = filtered[row]
        if isMultiSelect {
            let key = item.storageID
            if selectedIDs.contains(key) || selectedIDs.contains(item.rowID.rawValue) {
                selectedIDs.remove(key); selectedIDs.remove(item.rowID.rawValue)
                selectedOrder.removeAll { $0 == key || $0 == item.rowID.rawValue }
            } else {
                selectedIDs.insert(key); selectedOrder.append(key)
            }
            tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            refreshCount()
        } else {
            onCommitSingle?(item.storageID)
        }
    }

    @objc private func clearParentTapped() { onCommitSingle?(nil) }
    @objc private func clearMultiTapped() { selectedIDs.removeAll(); selectedOrder.removeAll(); tableView.reloadData(); refreshCount() }
    @objc private func confirmMultiTapped() { onCommitMulti?(selectedOrder) }
    @objc private func cancelTapped() { onDismiss() }
}
#endif
