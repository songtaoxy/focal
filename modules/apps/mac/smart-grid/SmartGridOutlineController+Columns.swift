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

    func makeApplySignature(
        tasks: [TaskNode],
        snapshot: TaskGridSnapshot?,
        viewSpec: ViewSpec?,
        isSearchActive: Bool,
        highlightedAnchor: AnchorID?,
        columnRevision: Int
    ) -> String {
        let taskSig = tasks.map { "\($0.hashValue)" }.joined(separator: ",")
        let rollupSig: String
        if let r = snapshot?.totalRollup {
            rollupSig = "\(r.totalCount):\(r.leafCount):\(r.doneLeafCount):\(r.activeLeafCount):\(r.weightedProgress):\(r.estimatedMinutesSum):\(r.actualMinutesSum)"
        } else {
            rollupSig = "nil"
        }
        let highlightSig = highlightedAnchor.map { "\($0)" } ?? ""
        return "\(viewSpec?.id ?? "default")|\(viewSpec?.groupBy.rawValue ?? "none")|\(viewSpec?.showLeafRollup ?? true)|\(columnRevision)|\(isSearchActive)|\(highlightSig)|\(rollupSig)|\(taskSig)"
    }
}
#endif
