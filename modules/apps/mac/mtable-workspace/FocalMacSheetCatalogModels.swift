#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

/// Logical role of a sheet tab inside `focal.mtable`.
enum FocalSheetKind: String, Equatable, Sendable {
    case tasks
    case contacts
    case generic

    static func resolve(for entry: PackageTableEntry) -> FocalSheetKind {
        resolve(tableID: entry.id, isPrimary: entry.isPrimary)
    }

    static func resolve(tableID: String, isPrimary: Bool = false) -> FocalSheetKind {
        if isPrimary || tableID == FocalMTableIdentifiers.primaryTableID {
            return .tasks
        }
        if tableID == FocalMTableIdentifiers.contactsTableID {
            return .contacts
        }
        return .generic
    }

    static func legacyTab(for tableID: String) -> FocalMacSheetTab? {
        switch resolve(tableID: tableID) {
        case .tasks: return .tasks
        case .contacts: return .contacts
        case .generic: return nil
        }
    }
}

/// UI-facing metadata descriptor derived from `PackageMultiTableStore` (`focal.mtable/tables.json`).
struct FocalSheetDescriptor: Identifiable, Equatable, Sendable {
    let id: String
    var title: String
    let datasetID: DatasetID
    var order: Int
    let isPrimary: Bool
    let isSyncedTab: Bool
    let relativePath: String?
    let kind: FocalSheetKind
    var rowCount: Int?
    var columnCount: Int?
    var revision: UInt64?
    var columnsSummary: [PackageTableColumnSummary]?

    var canDelete: Bool { !isPrimary }
    var canRename: Bool { true }

    var legacyTab: FocalMacSheetTab? {
        switch kind {
        case .tasks: return .tasks
        case .contacts: return .contacts
        case .generic: return nil
        }
    }

    var iconName: String {
        switch kind {
        case .tasks: return "checklist"
        case .contacts: return "person.2"
        case .generic: return isSyncedTab ? "arrow.triangle.2.circlepath" : "tablecells"
        }
    }

    init(entry: PackageTableEntry) {
        self.id = entry.id
        self.title = entry.title
        self.datasetID = entry.datasetID
        self.order = entry.order
        self.isPrimary = entry.isPrimary
        self.isSyncedTab = entry.isSyncedTab
        self.relativePath = entry.relativePath
        self.kind = FocalSheetKind.resolve(for: entry)
        self.rowCount = entry.rowCount
        self.columnCount = entry.columnCount
        self.revision = entry.revision
        self.columnsSummary = entry.columnsSummary
    }
}

/// Cached per-table snapshot, raw rows, and selection state keyed by `tableID`.
struct FocalSheetState {
    var snapshot: DatasetSnapshot
    var rows: [(id: RowID, rawCells: [ColumnID: String?])]
    var sourceRevision: UInt64
    var renderRevision: UInt64
    var selectedRowID: RowID?
    var selectedColumnID: ColumnID?

    var rowCount: Int { rows.count }
    var schema: TableSchema { snapshot.schema }

    func rawValue(rowID: RowID, columnID: ColumnID) -> String {
        (rows.first(where: { $0.id == rowID })?.rawCells[columnID] ?? nil) ?? ""
    }

    func displayTitle(for rowID: RowID) -> String {
        guard let row = rows.first(where: { $0.id == rowID }) else { return rowID.rawValue }
        let primaryCol = schema.columns.first(where: \.isPrimary)?.id ?? schema.columns.first?.id
        if let primaryCol, let val = (row.rawCells[primaryCol] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty {
            return val
        }
        return rowID.rawValue
    }
}

/// Generic navigation return target supporting jumps from any source table, row, column, and view/mode.
struct FocalSheetReturnTarget: Identifiable, Equatable, Sendable {
    let tableID: String
    let tableTitle: String
    let viewID: ViewID?
    let mode: FocalMacComplexityMode?
    let rowID: RowID
    let columnID: ColumnID?
    let rowTitle: String

    init(
        tableID: String,
        tableTitle: String,
        viewID: ViewID? = nil,
        mode: FocalMacComplexityMode? = nil,
        rowID: RowID,
        columnID: ColumnID? = nil,
        rowTitle: String
    ) {
        self.tableID = tableID
        self.tableTitle = tableTitle.isEmpty ? tableID : tableTitle
        self.viewID = viewID
        self.mode = mode
        self.rowID = rowID
        self.columnID = columnID
        let trimmed = rowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rowTitle = trimmed.isEmpty ? rowID.rawValue : trimmed
    }

    init(legacy: FocalTaskReturnTarget) {
        self.init(
            tableID: legacy.table,
            tableTitle: legacy.table == FocalMTableIdentifiers.primaryTableID ? "任务" : legacy.table,
            viewID: legacy.mode.viewID,
            mode: legacy.mode,
            rowID: legacy.rowID,
            columnID: legacy.columnID,
            rowTitle: legacy.taskTitle
        )
    }

    var id: String {
        "\(tableID)|\(viewID?.rawValue ?? "")|\(mode?.rawValue ?? "")|\(rowID.rawValue)|\(columnID?.rawValue ?? "")"
    }

    /// Backward-compatibility alias for views reading `target.table`.
    var table: String { tableID }

    /// Backward-compatibility alias for views reading `target.taskTitle`.
    var taskTitle: String { rowTitle }
}

/// One-shot reveal directive targeting any table in `focal.mtable`.
struct FocalSheetRevealTarget: Equatable, Sendable {
    let tableID: String
    let rowID: RowID
    let columnID: ColumnID?
    let token: UInt64

    var tab: FocalMacSheetTab? {
        FocalSheetKind.legacyTab(for: tableID)
    }
}

/// Default schema and view builders when creating new generic sheets.
enum FocalSheetCatalogDefaults {
    static let primaryTitleColumnID = ColumnID("col_title")
    static let noteColumnID = ColumnID("col_remark")

    static func blankSchema() -> TableSchema {
        TableSchema(columns: [
            ColumnDefinition(id: primaryTitleColumnID, name: "名称", typeID: .text, isPrimary: true),
            ColumnDefinition(id: noteColumnID, name: "备注", typeID: .text)
        ])
    }

    static func defaultViews(datasetID: DatasetID, schema: TableSchema) -> [TableViewConfig] {
        [
            TableViewConfig(
                id: ViewID("view_\(datasetID.rawValue)_grid"),
                datasetID: datasetID,
                name: "全部记录",
                kind: .grid,
                visibleColumnIDs: schema.columns.map(\.id)
            )
        ]
    }
}
#endif
