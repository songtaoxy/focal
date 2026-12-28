import FocalVaultBridge
import Foundation
import MTableKernel
import SwiftUI

/// Cross-platform contact option shared by macOS AppKit popover and SwiftUI record-form inspector.
struct FocalContactPickerItem: Identifiable, Equatable, Sendable {
    let rowID: RowID, uid: String, name: String, handle: String, role: String, dept: String, phone: String, email: String, isActive: Bool
    var id: String { rowID.rawValue }

    var displayName: String {
        for c in [name, handle, uid] {
            let t = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return rowID.rawValue
    }

    var subtitle: String {
        let h = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        return [h.isEmpty ? nil : "@\(h)", dept.isEmpty ? nil : dept, role.isEmpty ? nil : role, phone.isEmpty ? nil : phone, email.isEmpty ? nil : email]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func matches(query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return true }
        return [name, handle, dept, role, phone, email, uid].contains { $0.lowercased().contains(needle) }
    }

    static func from(row: (id: RowID, rawCells: [ColumnID: String?])) -> FocalContactPickerItem {
        func val(_ col: ColumnID) -> String { (row.rawCells[col] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        return FocalContactPickerItem(
            rowID: row.id, uid: val(FocalMTableColumns.contactUID), name: val(FocalMTableColumns.contactName),
            handle: val(FocalMTableColumns.contactHandle), role: val(FocalMTableColumns.contactRole),
            dept: val(FocalMTableColumns.contactDept), phone: val(FocalMTableColumns.contactPhone),
            email: val(FocalMTableColumns.contactEmail), isActive: val(FocalMTableColumns.contactStatus).lowercased() != "inactive"
        )
    }

    static func fromRows(_ rows: [(id: RowID, rawCells: [ColumnID: String?])]) -> [FocalContactPickerItem] { rows.map(from(row:)) }

    static func parseTokens(raw: String, isMultiSelect: Bool) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return isMultiSelect ? FocalContactReferenceCodec.decodeList(trimmed) : [trimmed]
    }

    static func match(token: String, in items: [FocalContactPickerItem]) -> FocalContactPickerItem? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let target = FocalContactReferenceCodec.decode(t)
        let idNeedle = target?.objectID ?? t
        if let byID = items.first(where: { $0.rowID.rawValue == idNeedle || (!$0.uid.isEmpty && $0.uid == idNeedle) }) { return byID }
        let nameNeedle = (target?.fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? t).lowercased()
        let stripped = nameNeedle.hasPrefix("@") ? String(nameNeedle.dropFirst()) : nameNeedle
        if let byName = items.first(where: { $0.name.lowercased() == nameNeedle }) { return byName }
        return items.first {
            let h = $0.handle.lowercased()
            let sh = h.hasPrefix("@") ? String(h.dropFirst()) : h
            return !h.isEmpty && (h == nameNeedle || sh == stripped)
        }
    }

    static func encodeSelection(tokens: [String], isMultiSelect: Bool, items: [FocalContactPickerItem]) -> String {
        if isMultiSelect {
            return FocalContactReferenceCodec.encodeList(tokens.map { match(token: $0, in: items)?.displayName ?? FocalContactReferenceCodec.displayName(from: $0) })
        }
        guard let first = tokens.first else { return "" }
        if let m = match(token: first, in: items) {
            return FocalContactReferenceCodec.encode(FocalContactReferenceCodec.makeTarget(rowID: m.rowID, name: m.displayName))
        }
        return first
    }
}

/// Cross-platform people picker field for single-select (`owner`/`reporter`/`reviewer`)
/// and multi-select (`members`/`watchers`) columns inside `FocalRecordFormFieldRowView`.
struct FocalRecordFormPeoplePickerView: View {
    let columnID: ColumnID
    let isMultiSelect: Bool
    let rawValue: String
    let contacts: [FocalContactPickerItem]
    let onCommitValue: (String) -> Void
    var onCreateContact: ((String) async -> FocalContactPickerItem?)? = nil
    var onJumpToContact: ((RowID?, String?, ColumnID) -> Void)? = nil
    var onManageContacts: (() -> Void)? = nil

    @State private var isPopoverOpen = false
    @State private var searchQuery = ""
    @State private var draftMultiNames: [String] = []
    @State private var newContactName = ""
    @State private var isCreatingInline = false

    private var currentTokens: [String] { FocalContactPickerItem.parseTokens(raw: rawValue, isMultiSelect: isMultiSelect) }
    private var filteredContacts: [FocalContactPickerItem] { contacts.filter { $0.matches(query: searchQuery) } }

    var body: some View {
        HStack(spacing: 6) {
            if currentTokens.isEmpty {
                Text("未选择人员").font(.subheadline).foregroundStyle(.tertiary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) { ForEach(currentTokens, id: \.self, content: selectedChip) }
                }
            }
            Spacer(minLength: 4)
            Button {
                searchQuery = ""; isCreatingInline = false; newContactName = ""
                draftMultiNames = currentTokens.map(resolveDisplayName)
                isPopoverOpen = true
            } label: {
                Label(isMultiSelect ? "选择" : (currentTokens.isEmpty ? "选择" : "更换"), systemImage: "person.badge.plus").font(.caption)
            }
            .buttonStyle(.bordered).controlSize(.mini)
            .popover(isPresented: $isPopoverOpen, arrowEdge: .bottom) { popoverBody }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectedChip(for token: String) -> some View {
        let matched = FocalContactPickerItem.match(token: token, in: contacts)
        let label = matched?.displayName ?? FocalContactReferenceCodec.displayName(from: token)
        return HStack(spacing: 3) {
            Text(label).font(.caption.weight(.medium)).lineLimit(1)
            if let onJumpToContact {
                Button { onJumpToContact(matched?.rowID, token, columnID) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .semibold))
                }.buttonStyle(.plain).help("查看人员『\(label)』")
            }
            Button { removeToken(token) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
            }.buttonStyle(.plain).foregroundStyle(.secondary).help("移除 \(label)")
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.12), in: Capsule())
    }

    private var popoverBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isMultiSelect ? "选择人员（可多选）" : "选择人员").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(filteredContacts.count) 人").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            TextField("搜索姓名、别名、部门、手机、邮箱…", text: $searchQuery).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if filteredContacts.isEmpty {
                        Text("无匹配联系人").font(.caption).foregroundStyle(.secondary).padding(.vertical, 12).frame(maxWidth: .infinity)
                    } else {
                        ForEach(filteredContacts, content: candidateRow)
                    }
                }
            }.frame(height: 190)
            if isCreatingInline {
                HStack(spacing: 6) {
                    TextField("输入新人员姓名", text: $newContactName).textFieldStyle(.roundedBorder).onSubmit(createAndSelectInline)
                    Button("创建并选中", action: createAndSelectInline).buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(newContactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Divider()
            HStack(spacing: 6) {
                if onCreateContact != nil {
                    Button("+ 新建人员") {
                        newContactName = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines); isCreatingInline.toggle()
                    }.buttonStyle(.borderless).controlSize(.small)
                }
                if let onManageContacts {
                    Button("管理通讯录 ↗") { isPopoverOpen = false; onManageContacts() }.buttonStyle(.borderless).controlSize(.small)
                }
                Spacer()
                Button("清空") {
                    if isMultiSelect { draftMultiNames.removeAll() } else { onCommitValue(""); isPopoverOpen = false }
                }.controlSize(.small)
                if isMultiSelect {
                    Button("应用") { onCommitValue(FocalContactReferenceCodec.encodeList(draftMultiNames)); isPopoverOpen = false }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
        }
        .padding(12).frame(width: 320)
    }

    private func candidateRow(_ item: FocalContactPickerItem) -> some View {
        let isSelected = isItemSelected(item)
        return Button {
            if isMultiSelect {
                if let idx = draftMultiNames.firstIndex(of: item.displayName) { draftMultiNames.remove(at: idx) }
                else { draftMultiNames.append(item.displayName) }
            } else {
                onCommitValue(FocalContactReferenceCodec.encode(FocalContactReferenceCodec.makeTarget(rowID: item.rowID, name: item.displayName)))
                isPopoverOpen = false
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isMultiSelect ? (isSelected ? "checkmark.square.fill" : "square") : (isSelected ? "checkmark.circle.fill" : "person.circle"))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayName).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    if !item.subtitle.isEmpty { Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
            }
            .padding(.horizontal, 6).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func resolveDisplayName(_ token: String) -> String {
        FocalContactPickerItem.match(token: token, in: contacts)?.displayName ?? FocalContactReferenceCodec.displayName(from: token)
    }

    private func isItemSelected(_ item: FocalContactPickerItem) -> Bool {
        if isMultiSelect { return draftMultiNames.contains(item.displayName) }
        guard let first = currentTokens.first else { return false }
        return FocalContactPickerItem.match(token: first, in: contacts)?.rowID == item.rowID
    }

    private func removeToken(_ token: String) {
        if isMultiSelect {
            let remaining = currentTokens.filter { $0 != token }
            onCommitValue(FocalContactPickerItem.encodeSelection(tokens: remaining, isMultiSelect: true, items: contacts))
        } else { onCommitValue("") }
    }

    private func createAndSelectInline() {
        let trimmed = newContactName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let onCreateContact else { return }
        Task {
            guard let created = await onCreateContact(trimmed) else { return }
            if isMultiSelect {
                if !draftMultiNames.contains(created.displayName) { draftMultiNames.append(created.displayName) }
                isCreatingInline = false; newContactName = ""
            } else {
                onCommitValue(FocalContactReferenceCodec.encode(FocalContactReferenceCodec.makeTarget(rowID: created.rowID, name: created.displayName)))
                isPopoverOpen = false
            }
        }
    }
}
