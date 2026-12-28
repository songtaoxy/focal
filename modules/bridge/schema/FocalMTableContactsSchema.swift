import Foundation
import MTableKernel

public extension FocalMTableIdentifiers {
    static let contactsTableID = "tbl_contacts"
    static let contactsDatasetID = DatasetID("ds_focal_contacts")
    static let contactsGridViewID = ViewID("view_contacts_grid")
}

public extension FocalMTableSchemaBootstrap {
    /// Schema for the `tbl_contacts` sub-table backing task people references.
    static let contactsSchema = TableSchema(columns: [
        ColumnDefinition(
            id: FocalMTableColumns.contactUID,
            name: "唯一ID",
            typeID: ExtendedFieldTypeID.uniqueID.fieldTypeID,
            isReadOnly: true
        ),
        ColumnDefinition(
            id: FocalMTableColumns.contactName,
            name: "姓名",
            typeID: .text,
            isPrimary: true
        ),
        ColumnDefinition(id: FocalMTableColumns.contactHandle, name: "别名/代号", typeID: .text),
        ColumnDefinition(id: FocalMTableColumns.contactRole, name: "角色", typeID: .text),
        ColumnDefinition(id: FocalMTableColumns.contactDept, name: "部门", typeID: .text),
        ColumnDefinition(
            id: FocalMTableColumns.contactPhone,
            name: "手机号",
            typeID: ExtendedFieldTypeID.phone.fieldTypeID
        ),
        ColumnDefinition(
            id: FocalMTableColumns.contactEmail,
            name: "邮箱",
            typeID: ExtendedFieldTypeID.email.fieldTypeID
        ),
        ColumnDefinition(
            id: FocalMTableColumns.contactStatus,
            name: "状态",
            typeID: .singleSelect,
            options: [
                SelectOption(id: "active", label: "active", color: .emerald),
                SelectOption(id: "inactive", label: "inactive", color: .slate)
            ]
        ),
        ColumnDefinition(id: FocalMTableColumns.contactRemark, name: "备注", typeID: .text)
    ])

    static let contactsDefaultViews: [TableViewConfig] = [
        TableViewConfig(
            id: FocalMTableIdentifiers.contactsGridViewID,
            datasetID: FocalMTableIdentifiers.contactsDatasetID,
            name: "全部联系人",
            kind: .grid,
            visibleColumnIDs: contactsSchema.columns.map(\.id)
        )
    ]
}

/// Codec and matcher for `tbl_contacts` single-person `ReferenceTarget` JSON cells
/// and multi-person comma-separated lists.
public enum FocalContactReferenceCodec {
    public static let providerID = "focal"
    public static let defaultWorkspaceID = "local"
    public static let objectType = FocalMTableIdentifiers.contactsTableID

    public static func makeTarget(
        rowID: RowID,
        name: String,
        workspaceID: String = defaultWorkspaceID
    ) -> ReferenceTarget {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReferenceTarget(
            providerID: providerID,
            workspaceID: workspaceID,
            objectType: objectType,
            objectID: rowID.rawValue,
            fallbackTitle: trimmedName.isEmpty ? rowID.rawValue : trimmedName
        )
    }

    public static func encode(_ target: ReferenceTarget) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(target),
              let json = String(data: data, encoding: .utf8) else {
            return target.fallbackTitle
        }
        return json
    }

    public static func decode(_ raw: String?) -> ReferenceTarget? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.hasPrefix("{"),
              trimmed.hasSuffix("}"),
              let data = trimmed.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(ReferenceTarget.self, from: data)
    }

    public static func displayName(from raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return ""
        }
        if let target = decode(trimmed) {
            let fallback = target.fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return fallback.isEmpty ? target.objectID : fallback
        }
        return trimmed
    }

    public static func encodeList(_ items: [String]) -> String {
        deduplicatePreservingOrder(items).joined(separator: ", ")
    }

    public static func decodeList(_ raw: String?) -> [String] {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return []
        }
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        let separators = CharacterSet(charactersIn: ",，;\n")
        let parts = trimmed.components(separatedBy: separators)
        return deduplicatePreservingOrder(parts)
    }

    public static func contactDisplayName(for row: (id: RowID, rawCells: [ColumnID: String?])) -> String {
        let candidates: [String?] = [
            row.rawCells[FocalMTableColumns.contactName] ?? nil,
            row.rawCells[FocalMTableColumns.contactHandle] ?? nil,
            row.rawCells[FocalMTableColumns.contactUID] ?? nil
        ]
        for candidate in candidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty {
                return trimmed
            }
        }
        return row.id.rawValue
    }

    public static func matchContactRow(
        for token: String?,
        in rows: [(id: RowID, rawCells: [ColumnID: String?])]
    ) -> (id: RowID, rawCells: [ColumnID: String?])? {
        guard let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }

        if let target = decode(trimmed) {
            if let byID = matchByRowOrUID(target.objectID, in: rows) {
                return byID
            }
            let fallback = target.fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fallback.isEmpty {
                return matchByNameOrHandle(fallback, in: rows)
            }
            return nil
        }

        if let byID = matchByRowOrUID(trimmed, in: rows) {
            return byID
        }
        return matchByNameOrHandle(trimmed, in: rows)
    }

    private static func matchByRowOrUID(
        _ idToken: String,
        in rows: [(id: RowID, rawCells: [ColumnID: String?])]
    ) -> (id: RowID, rawCells: [ColumnID: String?])? {
        let target = idToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        return rows.first { row in
            if row.id.rawValue == target { return true }
            let uid = (row.rawCells[FocalMTableColumns.contactUID] ?? nil)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return uid == target
        }
    }

    private static func matchByNameOrHandle(
        _ query: String,
        in rows: [(id: RowID, rawCells: [ColumnID: String?])]
    ) -> (id: RowID, rawCells: [ColumnID: String?])? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        let strippedNeedle = needle.hasPrefix("@") ? String(needle.dropFirst()) : needle

        if let byName = rows.first(where: { row in
            let name = (row.rawCells[FocalMTableColumns.contactName] ?? nil)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return name == needle
        }) {
            return byName
        }

        return rows.first { row in
            guard let rawHandle = (row.rawCells[FocalMTableColumns.contactHandle] ?? nil)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
                  !rawHandle.isEmpty else {
                return false
            }
            let strippedHandle = rawHandle.hasPrefix("@") ? String(rawHandle.dropFirst()) : rawHandle
            return rawHandle == needle || strippedHandle == strippedNeedle
        }
    }

    private static func deduplicatePreservingOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}
