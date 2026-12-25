#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Pure `CALayer`-backed borderless capsule chip (zero `NSHostingView`, zero border stroke).
@MainActor
final class SmartGridCapsuleView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var tint: FocalAdaptiveColor = FocalColorPalette.neutralTag

    init(monospacedNumeric: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0
        translatesAutoresizingMaskIntoConstraints = false
        let size = FocalTypography.pillLabelMetric.pointSize
        label.font = monospacedNumeric ? .monospacedDigitSystemFont(ofSize: size, weight: .medium) : .systemFont(ofSize: size, weight: .medium)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        pinHorizontal(label, leading: 6, trailing: 6)
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(text: String, tint: FocalAdaptiveColor) {
        self.tint = tint
        label.stringValue = text
        label.textColor = SmartGridPalette.nsColor(tint)
        updateLayerFill()
    }

    override func layout() { super.layout(); layer?.cornerRadius = bounds.height / 2 }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateLayerFill() }

    private func updateLayerFill() {
        let alphaScale = SmartGridPalette.isDark(effectiveAppearance) ? 0.22 : 0.14
        layer?.backgroundColor = SmartGridPalette.cgColor(tint, for: effectiveAppearance, alphaScale: alphaScale)
    }
}

/// Pure AppKit `NSOutlineView` cell reuse factory (strictly no `NSHostingView` embedding).
@MainActor
enum SmartGridCellFactory {
    static let groupRowHeight: CGFloat = 28
    static let taskRowHeight: CGFloat = 30
    static let groupID = NSUserInterfaceItemIdentifier("SmartGrid.cell.group")
    static let statusID = NSUserInterfaceItemIdentifier("SmartGrid.cell.status")
    static let titleID = NSUserInterfaceItemIdentifier("SmartGrid.cell.title")
    static let pillID = NSUserInterfaceItemIdentifier("SmartGrid.cell.pill")
    static let textID = NSUserInterfaceItemIdentifier("SmartGrid.cell.text")
    static let numericID = NSUserInterfaceItemIdentifier("SmartGrid.cell.numeric")

    static func makeGroupCell(in outlineView: NSOutlineView, item: SmartGridGroupItem) -> NSView {
        let cell = reuse(groupID, in: outlineView) { SmartGridGroupCellView(identifier: groupID) }
        cell.configure(group: item)
        return cell
    }

    static func makeCell(
        for task: TaskNode,
        column: SmartGridColumnSpec,
        in outlineView: NSOutlineView,
        onToggleStatus: @escaping (AnchorID, TaskStatus) -> Void,
        onCommitTitle: ((AnchorID, String) -> Void)? = nil
    ) -> NSView {
        switch column.kind {
        case .status:
            let cell = reuse(statusID, in: outlineView) { SmartGridStatusCellView(identifier: statusID) }
            cell.configure(anchorID: task.anchorID, status: task.status, onToggleStatus: onToggleStatus)
            return cell
        case .title:
            let cell = reuse(titleID, in: outlineView) { SmartGridTitleCellView(identifier: titleID) }
            cell.configure(task: task, onCommitTitle: onCommitTitle)
            return cell
        case .priority:
            let cell = reuse(pillID, in: outlineView) { SmartGridPillCellView(identifier: pillID) }
            cell.configurePriority(task.meta.priority)
            return cell
        case .tags:
            let cell = reuse(pillID, in: outlineView) { SmartGridPillCellView(identifier: pillID) }
            cell.configureTags(isPrivate: task.meta.isPrivate, tags: task.meta.tags)
            return cell
        case .management(let key):
            return SmartGridManagementCellFactory.makeCell(for: task, column: column, key: key, in: outlineView)
        default:
            let id = column.isNumeric ? numericID : textID
            let cell = reuse(id, in: outlineView) { SmartGridTextCellView(identifier: id, isNumeric: column.isNumeric) }
            let text = SmartGridColumnRegistry.displayText(for: task, column: column)
            cell.configure(text: text, isMuted: text == "—" || task.status == .done || task.status == .canceled)
            return cell
        }
    }

    private static func reuse<T: NSView>(_ id: NSUserInterfaceItemIdentifier, in ov: NSOutlineView, make: () -> T) -> T {
        (ov.makeView(withIdentifier: id, owner: nil) as? T) ?? make()
    }
}

@MainActor
private extension NSView {
    func pinHorizontal(_ child: NSView, leading: CGFloat, trailing: CGFloat, exact: Bool = true) {
        child.translatesAutoresizingMaskIntoConstraints = false
        addSubview(child)
        let trail = exact
            ? child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailing)
            : child.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -trailing)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            child.centerYAnchor.constraint(equalTo: centerYAnchor),
            trail,
        ])
    }
}

@MainActor
final class SmartGridGroupCellView: NSTableCellView {
    private let titleField = NSTextField(labelWithString: "")
    private let countPill = SmartGridCapsuleView(monospacedNumeric: true)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        titleField.font = .systemFont(ofSize: FocalTypography.sectionHeaderMetric.pointSize, weight: .semibold)
        titleField.textColor = SmartGridPalette.nsColor(FocalColorPalette.primaryText)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleField); addSubview(countPill)
        NSLayoutConstraint.activate([
            titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            countPill.leadingAnchor.constraint(equalTo: titleField.trailingAnchor, constant: 8),
            countPill.centerYAnchor.constraint(equalTo: centerYAnchor),
            countPill.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(group: SmartGridGroupItem) {
        titleField.stringValue = group.title
        let est = group.rollup?.estimatedMinutesSum ?? 0
        let text = est > 0 ? "\(group.tasks.count) · \(FocalDurationFormatter.format(minutes: est))" : "\(group.tasks.count)"
        countPill.configure(text: text, tint: FocalColorPalette.secondaryText)
    }
}

@MainActor
final class SmartGridStatusCellView: NSTableCellView {
    private let button = NSButton()
    private var anchorID: AnchorID?
    private var currentStatus: TaskStatus = .todo
    private var onToggle: ((AnchorID, TaskStatus) -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        button.isBordered = false; button.bezelStyle = .inline; button.imagePosition = .imageOnly
        button.target = self; button.action = #selector(handleTap)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(anchorID: AnchorID, status: TaskStatus, onToggleStatus: @escaping (AnchorID, TaskStatus) -> Void) {
        self.anchorID = anchorID; self.currentStatus = status; self.onToggle = onToggleStatus
        let symbol: String
        switch status {
        case .todo: symbol = "circle"
        case .doing: symbol = "circle.lefthalf.filled"
        case .blocked: symbol = "exclamationmark.circle.fill"
        case .done: symbol = "checkmark.circle.fill"
        case .canceled: symbol = "xmark.circle.fill"
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: status.rawValue)?.withSymbolConfiguration(cfg)
        button.contentTintColor = SmartGridPalette.nsColor(FocalColorPalette.statusToken(for: status))
        button.toolTip = "\(status.dslToken) — 点击切换五态"
    }

    @objc private func handleTap() {
        if let anchorID { onToggle?(anchorID, SmartGridKeyHandler.nextFiveState(from: currentStatus)) }
    }
}

@MainActor
final class SmartGridTitleCellView: NSTableCellView {
    private let field = NSTextField(labelWithString: "")
    private let editor = SmartGridInlineEditor()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        field.lineBreakMode = .byTruncatingTail; field.maximumNumberOfLines = 1
        editor.attach(to: field)
        pinHorizontal(field, leading: 2, trailing: 6)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(task: TaskNode, onCommitTitle: ((AnchorID, String) -> Void)? = nil) {
        let closed = task.status == .done || task.status == .canceled
        let color = SmartGridPalette.nsColor(closed ? FocalColorPalette.tertiaryText : FocalColorPalette.primaryText)
        let font = NSFont.systemFont(ofSize: FocalTypography.bodyMetric.pointSize - 1, weight: task.status == .doing ? .medium : .regular)
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if closed { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        field.attributedStringValue = NSAttributedString(string: task.title, attributes: attrs)
        editor.updateContext(anchorID: task.anchorID, title: task.title, onCommit: onCommitTitle)
    }

    func beginInlineRename() { editor.beginEditing() }
}

@MainActor
final class SmartGridPillCellView: NSTableCellView {
    private let stack = NSStackView()
    private let pills = [SmartGridCapsuleView(), SmartGridCapsuleView()]
    private let emptyLabel = NSTextField(labelWithString: "—")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        stack.orientation = .horizontal; stack.spacing = 4; stack.alignment = .centerY
        pills.forEach { stack.addArrangedSubview($0) }
        emptyLabel.font = .systemFont(ofSize: FocalTypography.captionMetric.pointSize)
        emptyLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.tertiaryText)
        pinHorizontal(stack, leading: 2, trailing: 2, exact: false)
        pinHorizontal(emptyLabel, leading: 4, trailing: 4, exact: false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configurePriority(_ priority: Priority?) {
        apply(priority.map { [($0.dslToken, FocalColorPalette.priorityToken(for: $0))] } ?? [])
    }

    func configureTags(isPrivate: Bool, tags: [String]) {
        var display: [(String, FocalAdaptiveColor)] = isPrivate ? [("#private", FocalColorPalette.privateFence)] : []
        for tag in tags where display.count < pills.count { display.append((tag, FocalColorPalette.tagToken(for: tag))) }
        apply(display)
    }

    private func apply(_ items: [(String, FocalAdaptiveColor)]) {
        emptyLabel.isHidden = !items.isEmpty
        for idx in pills.indices {
            pills[idx].isHidden = idx >= items.count
            if idx < items.count { pills[idx].configure(text: items[idx].0, tint: items[idx].1) }
        }
    }
}

@MainActor
final class SmartGridTextCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, isNumeric: Bool) {
        super.init(frame: .zero)
        self.identifier = identifier
        let size = FocalTypography.captionMetric.pointSize
        label.font = isNumeric ? .monospacedDigitSystemFont(ofSize: size, weight: .medium) : .systemFont(ofSize: size, weight: .regular)
        label.alignment = isNumeric ? .right : .left
        label.lineBreakMode = .byTruncatingTail
        pinHorizontal(label, leading: 4, trailing: 4)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(text: String, isMuted: Bool) {
        label.stringValue = text
        label.textColor = SmartGridPalette.nsColor(isMuted ? FocalColorPalette.tertiaryText : FocalColorPalette.secondaryText)
    }
}
#endif
