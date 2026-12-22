#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Thin `NSOutlineView` subclass forwarding keyboard events to `SmartGridKeyHandler`.
@MainActor
final class SmartGridOutlineView: NSOutlineView {
    var keyHandler: SmartGridKeyHandler?

    override func keyDown(with event: NSEvent) {
        if let keyHandler, keyHandler.handle(event: event, in: self) {
            return
        }
        super.keyDown(with: event)
    }
}

/// Lightweight row view rendering continuous-curvature highlight tint without default system blue glare.
@MainActor
final class SmartGridRowView: NSTableRowView {
    var isGroupRow: Bool = false { didSet { needsDisplay = true } }
    var isDeepLinkHighlighted: Bool = false { didSet { needsDisplay = true } }

    override func drawBackground(in dirtyRect: NSRect) {
        if isGroupRow {
            SmartGridPalette.nsColor(FocalColorPalette.tier1Surface).setFill()
            dirtyRect.fill()
            return
        }
        if isDeepLinkHighlighted {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6)
            SmartGridPalette.nsColor(FocalColorPalette.accent, alphaScale: 0.14).setFill()
            path.fill(); return
        }
        SmartGridPalette.nsColor(FocalColorPalette.tier0Surface).setFill()
        dirtyRect.fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6)
        SmartGridPalette.nsColor(FocalColorPalette.accent, alphaScale: 0.18).setFill()
        path.fill()
    }
}

/// Owns the virtualized `NSOutlineView`, scroll view, dynamic columns, and rollup footer.
@MainActor
final class SmartGridOutlineController: NSObject, NSOutlineViewDelegate {
    let containerView = SmartGridContainerView(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 446))
    let outlineView = SmartGridOutlineView(frame: NSRect(x: 0, y: 0, width: 800, height: 446))
    private let footerView = SmartGridRollupFooter(frame: .zero)
    private let columnRegistry = SmartGridColumnRegistry()
    let dataSource = SmartGridDataSource()
    private let keyHandler = SmartGridKeyHandler()

    private var footerHeightConstraint: NSLayoutConstraint?
    var collapsedGroupIDs: Set<String> = []
    var collapsedTaskAnchors: Set<AnchorID> = []
    private var isApplyingSnapshot = false
    private var highlightedAnchor: AnchorID?
    private var lastScrolledHighlight: AnchorID?

    var editingActions = SmartGridEditingActions()
    var onToggleStatus: ((AnchorID, TaskStatus) -> Void)? {
        didSet { keyHandler.onToggleStatus = onToggleStatus }
    }
    var onUndo: (() -> Void)? {
        didSet { keyHandler.onUndo = onUndo }
    }
    var onRedo: (() -> Void)? {
        didSet { keyHandler.onRedo = onRedo }
    }

    override init() {
        super.init()
        configureOutlineView()
        configureEditingHooks()
        configureLayout()
    }

    /// Incrementally updates columns, row data, expansion state, highlight, and footer rollup.
    func apply(
        tasks: [TaskNode],
        snapshot: TaskGridSnapshot?,
        viewSpec: ViewSpec?,
        isSearchActive: Bool,
        highlightedAnchor: AnchorID?
    ) {
        isApplyingSnapshot = true
        defer { isApplyingSnapshot = false }

        let previousHighlight = self.highlightedAnchor
        self.highlightedAnchor = highlightedAnchor

        let requestedColumns = viewSpec?.columns ?? []
        let previousColumns = columnRegistry.activeSpecs.map(\.id)
        columnRegistry.syncColumns(on: outlineView, requestedColumns: requestedColumns)
        let columnsChanged = previousColumns != columnRegistry.activeSpecs.map(\.id)

        let selectedAnchor = currentSelectedAnchor()
        let diff = dataSource.apply(
            tasks: tasks,
            snapshot: snapshot,
            groupBy: viewSpec?.groupBy ?? .none,
            isSearchActive: isSearchActive
        )

        if diff.structureChanged || columnsChanged {
            outlineView.reloadData()
            expandVisibleTree()
            syncOutlineViewport()
            restoreSelection(anchorID: selectedAnchor)
        } else {
            for groupID in diff.dirtyGroupIDs {
                if let group = dataSource.groupItem(id: groupID) {
                    outlineView.reloadItem(group, reloadChildren: false)
                }
            }
            for anchorID in diff.dirtyTaskAnchors {
                if let item = dataSource.taskItem(anchorID: anchorID) {
                    outlineView.reloadItem(item, reloadChildren: false)
                }
            }
            if previousHighlight != highlightedAnchor {
                reloadHighlightRow(previousHighlight)
                reloadHighlightRow(highlightedAnchor)
            }
        }

        if let highlightedAnchor, highlightedAnchor != lastScrolledHighlight,
           let item = dataSource.taskItem(anchorID: highlightedAnchor) {
            let row = outlineView.row(forItem: item)
            if row >= 0 {
                outlineView.scrollRowToVisible(row)
                lastScrolledHighlight = highlightedAnchor
            }
        }

        let showFooter = isSearchActive || (viewSpec?.showLeafRollup ?? true)
        footerView.isHidden = !showFooter
        footerHeightConstraint?.constant = showFooter ? SmartGridRollupFooter.defaultHeight : 0
        footerView.update(
            rollup: snapshot?.totalRollup,
            isSearchActive: isSearchActive,
            searchCount: tasks.count
        )
    }

    // MARK: - NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let group = item as? SmartGridGroupItem {
            return SmartGridCellFactory.makeGroupCell(in: outlineView, item: group)
        }
        guard let taskItem = item as? SmartGridTaskItem,
              let spec = columnRegistry.spec(for: tableColumn) else {
            return nil
        }
        let toggle = onToggleStatus ?? { _, _ in }
        return SmartGridCellFactory.makeCell(
            for: taskItem.task,
            column: spec,
            in: outlineView,
            onToggleStatus: toggle,
            onCommitTitle: editingActions.onCommitTitle
        )
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        if !isApplyingSnapshot { editingActions.onSelectTask?(currentSelectedAnchor()) }
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let rowView = SmartGridRowView(); rowView.isGroupRow = item is SmartGridGroupItem
        if let taskItem = item as? SmartGridTaskItem { rowView.isDeepLinkHighlighted = (taskItem.anchorID == highlightedAnchor) }
        return rowView
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is SmartGridGroupItem
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        item is SmartGridGroupItem ? SmartGridCellFactory.groupRowHeight : SmartGridCellFactory.taskRowHeight
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if !isApplyingSnapshot { recordExpansionChange(notification, expanded: true) }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if !isApplyingSnapshot { recordExpansionChange(notification, expanded: false) }
    }

    func outlineViewColumnDidResize(_ notification: Notification) {
        guard let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
              let spec = columnRegistry.spec(for: column) else {
            return
        }
        columnRegistry.recordWidth(column.width, forColumnID: spec.id)
    }

    // MARK: - Setup

    private func configureOutlineView() {
        outlineView.keyHandler = keyHandler
        outlineView.dataSource = dataSource
        outlineView.delegate = self
        outlineView.usesStaticContents = false
        outlineView.usesAutomaticRowHeights = false
        outlineView.rowHeight = SmartGridCellFactory.taskRowHeight
        outlineView.rowSizeStyle = .custom
        outlineView.intercellSpacing = NSSize(width: 6, height: 0)
        outlineView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outlineView.allowsMultipleSelection = false
        outlineView.allowsEmptySelection = true
        outlineView.floatsGroupRows = false
        outlineView.indentationPerLevel = 14
        outlineView.focusRingType = .none
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.headerView = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 800, height: 26))
        outlineView.wantsLayer = true
        outlineView.backgroundColor = SmartGridPalette.nsColor(FocalColorPalette.tier0Surface)

        scrollView.documentView = outlineView
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = SmartGridPalette.nsColor(FocalColorPalette.tier0Surface)
        scrollView.contentView.drawsBackground = true
        scrollView.contentView.backgroundColor = SmartGridPalette.nsColor(FocalColorPalette.tier0Surface)
        scrollView.wantsLayer = true
    }

    private func configureLayout() {
        containerView.wantsLayer = true
        containerView.onLayout = { [weak self] in self?.syncOutlineViewport() }
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        footerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(scrollView)
        containerView.addSubview(footerView)

        let heightConstraint = footerView.heightAnchor.constraint(equalToConstant: SmartGridRollupFooter.defaultHeight)
        footerHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: containerView.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerView.topAnchor),
            footerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            heightConstraint,
        ])
    }

    private func currentSelectedAnchor() -> AnchorID? {
        let row = outlineView.selectedRow
        guard row >= 0, let taskItem = outlineView.item(atRow: row) as? SmartGridTaskItem else {
            return nil
        }
        return taskItem.anchorID
    }

    private func restoreSelection(anchorID: AnchorID?) {
        guard let anchorID, let item = dataSource.taskItem(anchorID: anchorID) else { return }
        let row = outlineView.row(forItem: item)
        if row >= 0 {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    private func reloadHighlightRow(_ anchorID: AnchorID?) {
        guard let anchorID, let item = dataSource.taskItem(anchorID: anchorID) else { return }
        let row = outlineView.row(forItem: item)
        if row >= 0, let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) as? SmartGridRowView {
            rowView.isDeepLinkHighlighted = (anchorID == highlightedAnchor)
        }
    }
}
#endif
