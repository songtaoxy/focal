#if os(macOS)
import AppKit
import FocalCore

extension SmartGridOutlineController {
    func refreshColumnsFromPreferences() {
        let requestedColumns = columnPreferences.effectiveColumns(for: lastViewID, baseColumns: lastBaseColumns)
        let selectedAnchor = currentSelectedAnchor()
        columnRegistry.syncColumns(on: outlineView, requestedColumns: requestedColumns)
        outlineView.reloadData()
        expandVisibleTree()
        syncOutlineViewport()
        restoreSelection(anchorID: selectedAnchor)
    }

    func currentSelectedAnchor() -> AnchorID? {
        let row = outlineView.selectedRow
        guard row >= 0, let taskItem = outlineView.item(atRow: row) as? SmartGridTaskItem else {
            return nil
        }
        return taskItem.anchorID
    }

    func restoreSelection(anchorID: AnchorID?) {
        guard let anchorID, let item = dataSource.taskItem(anchorID: anchorID) else { return }
        let row = outlineView.row(forItem: item)
        if row >= 0 {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    func reloadHighlightRow(_ anchorID: AnchorID?) {
        guard let anchorID, let item = dataSource.taskItem(anchorID: anchorID) else { return }
        let row = outlineView.row(forItem: item)
        if row >= 0, let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false) as? SmartGridRowView {
            rowView.isDeepLinkHighlighted = (anchorID == highlightedAnchor)
        }
    }
}
#endif
