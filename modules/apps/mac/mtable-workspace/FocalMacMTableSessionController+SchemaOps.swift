#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

/// Dynamic schema column CRUD persisted to each sheet's `PackageStore`
/// via `appendAndCommit(.updateSchema)` and synced into the graph index.
@MainActor
extension FocalMacMTableSessionController {
    @discardableResult
    func addColumn(
        tableID: String,
        name: String,
        typeID: FieldTypeID,
        targetTableID: String? = nil,
        titleColumnID: ColumnID? = nil
    ) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        let newID = ColumnID("col_\(UUID().uuidString.prefix(8).lowercased())")
        var col = ColumnDefinition(id: newID, name: trimmed, typeID: typeID)
        if typeID == .reference {
            col = col.withReferenceConfig(tableID: targetTableID, titleColumnID: titleColumnID)
        }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: snap.schema.columns + [col], note: "已新增字段：\(trimmed)")
    }

    @discardableResult
    func renameColumn(tableID: String, columnID: ColumnID, to newName: String) async -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard snap.schema.column(id: columnID) != nil else { return false }
        let next = snap.schema.columns.map { $0.id == columnID ? $0.renamed(to: trimmed) : $0 }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: next, note: "已重命名字段：\(trimmed)")
    }

    @discardableResult
    func changeColumnType(tableID: String, columnID: ColumnID, to newType: FieldTypeID) async -> Bool {
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard snap.schema.column(id: columnID) != nil else { return false }
        let next = snap.schema.columns.map { $0.id == columnID ? $0.withType(newType) : $0 }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: next, note: "已更新字段类型：\(newType.displayTitle)")
    }

    @discardableResult
    func updateColumnOptions(tableID: String, columnID: ColumnID, options: [SelectOption]) async -> Bool {
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard let existing = snap.schema.column(id: columnID) else { return false }
        let next = snap.schema.columns.map { $0.id == columnID ? existing.withType(existing.typeID, options: options) : $0 }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: next, note: "已更新字段选项")
    }

    @discardableResult
    func updateColumnAttribute(tableID: String, columnID: ColumnID, key: String, value: String?) async -> Bool {
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard let col = snap.schema.column(id: columnID) else { return false }
        var attrs = col.unknownAttributes
        if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            attrs[key] = value
        } else {
            attrs.removeValue(forKey: key)
        }
        let updated = ColumnDefinition(
            id: col.id, name: col.name, typeID: col.typeID, options: col.options,
            isPrimary: col.isPrimary, isReadOnly: col.isReadOnly,
            localePolicy: col.localePolicy, unknownAttributes: attrs
        )
        let next = snap.schema.columns.map { $0.id == columnID ? updated : $0 }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: next, note: "已更新字段配置")
    }

    @discardableResult
    func deleteColumn(tableID: String, columnID: ColumnID) async -> Bool {
        guard let store = await ensureTableLoaded(tableID: tableID) else { return false }
        let snap = await store.snapshot
        guard snap.schema.columns.count > 1, let col = snap.schema.column(id: columnID), !col.isPrimary, !col.isReadOnly else {
            errorMessage = "主字段或只读系统字段不可删除"
            return false
        }
        let next = snap.schema.columns.filter { $0.id != columnID }
        return await commitSchemaUpdate(tableID: tableID, store: store, columns: next, note: "已删除字段：\(col.name)")
    }

    private func commitSchemaUpdate(tableID: String, store: PackageStore, columns: [ColumnDefinition], note: String) async -> Bool {
        do {
            _ = try await store.appendAndCommit(operation: .updateSchema(schema: TableSchema(columns: columns)))
            await reloadTable(tableID: tableID, store: store)
            syncGraphIndexTable(tableID)
            notifyWorkbenchChanged(for: tableID)
            lastSyncNote = note
            return true
        } catch {
            errorMessage = "更新字段失败：\(error.localizedDescription)"
            return false
        }
    }
}
#endif
