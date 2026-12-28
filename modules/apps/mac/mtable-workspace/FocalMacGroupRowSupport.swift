#if os(macOS)
import Foundation
import MTableKernel
import MTableLayout
import MTableSurface

/// Shared helpers keeping grouped synthetic rows (group headers and add-record footers)
/// aligned between 0-based `DatasetSnapshot` indices and 1-based geometry rows when
/// `GridDisplayOptions.usesSyntheticHeader` is true, while blocking edit/delete/select leakage.
enum FocalMacGroupRowSupport {
    /// Shifts 0-based snapshot group header indices into geometry row indices (`+offset`).
    static func shiftGroupHeaders(
        _ raw: [Int: GridGroupHeaderInfo],
        offset: Int
    ) -> [Int: GridGroupHeaderInfo] {
        guard offset > 0, !raw.isEmpty else { return raw }
        return Dictionary(uniqueKeysWithValues: raw.map { ($0.key + offset, $0.value) })
    }

    /// Returns group header/footer metadata for a geometry display row index.
    static func headerInfo(
        atDisplayRow displayRow: Int,
        groupHeaders: [Int: GridGroupHeaderInfo],
        usesSyntheticHeader: Bool
    ) -> GridGroupHeaderInfo? {
        let dataRow = displayRow - (usesSyntheticHeader ? 1 : 0)
        guard dataRow >= 0 else { return nil }
        return groupHeaders[dataRow]
    }

    /// Returns true if a 0-based snapshot data row index is a synthetic group header/footer.
    static func isSyntheticDataRow(
        _ dataRow: Int,
        groupHeaders: [Int: GridGroupHeaderInfo]
    ) -> Bool {
        groupHeaders[dataRow] != nil
    }

    /// Returns only real (non-synthetic) row IDs in snapshot display order.
    static func dataRowIDs(
        in snapshot: DatasetSnapshot,
        groupHeaders: [Int: GridGroupHeaderInfo]
    ) -> [RowID] {
        guard snapshot.rowCount > 0 else { return [] }
        return (0..<snapshot.rowCount).compactMap { idx in
            guard groupHeaders[idx] == nil else { return nil }
            return snapshot.rowID(at: idx)
        }
    }

    /// Returns the next/previous real (non-synthetic) geometry display row index.
    static func adjacentDataDisplayRow(
        from currentDisplayRow: Int,
        step: Int,
        snapshot: DatasetSnapshot,
        groupHeaders: [Int: GridGroupHeaderInfo],
        usesSyntheticHeader: Bool
    ) -> Int? {
        let offset = usesSyntheticHeader ? 1 : 0
        let minDisplay = offset
        let maxDisplay = offset + snapshot.rowCount - 1
        guard step != 0, minDisplay <= maxDisplay else { return nil }
        var candidate = currentDisplayRow + step
        while candidate >= minDisplay && candidate <= maxDisplay {
            let dataIdx = candidate - offset
            if groupHeaders[dataIdx] == nil { return candidate }
            candidate += step
        }
        return nil
    }

    /// Formats `PackageStorageError` and general errors into readable user-facing Chinese messages
    /// without modifying the upstream `mtable` package.
    static func formatError(_ error: Error) -> String {
        if let storageError = error as? PackageStorageError {
            if storageError.code == .invalidPackageLayout,
               storageError.message.localizedCaseInsensitiveContains("not found") {
                return "未找到目标记录，视图可能已刷新或该行为非数据行"
            }
            return storageError.description
        }
        return error.localizedDescription
    }
}

@MainActor
extension FocalMacTableHostView.Coordinator {
    func groupHeaderInfo(atDisplayRow displayRow: Int) -> GridGroupHeaderInfo? {
        FocalMacGroupRowSupport.headerInfo(
            atDisplayRow: displayRow,
            groupHeaders: groupHeadersByRowIndex,
            usesSyntheticHeader: true
        )
    }

    func isSyntheticDataRow(_ dataRow: Int) -> Bool {
        FocalMacGroupRowSupport.isSyntheticDataRow(dataRow, groupHeaders: groupHeadersByRowIndex)
    }

    func clearSelectionForSyntheticRow() {
        selection = nil
        controller.clearSelection()
        pushSnapshotAndRender()
    }

    func handleSyntheticRowClick(_ info: GridGroupHeaderInfo) {
        if !info.isAddRecordFooter {
            controller.mutateActiveWorkbenchState { state in
                if state.collapsedGroupKeys.contains(info.groupKey) {
                    state.collapsedGroupKeys.remove(info.groupKey)
                } else {
                    state.collapsedGroupKeys.insert(info.groupKey)
                }
            }
            return
        }
        clearSelectionForSyntheticRow()
    }
}
#endif
