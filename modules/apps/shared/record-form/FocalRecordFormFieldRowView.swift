import FocalVaultBridge
import Foundation
import MTableFormUI
import MTableKernel
import SwiftUI

/// Cross-platform field row replacing `MTableRecordFormView`'s embedded header/row stack so that
/// empty placeholders (including title) stay cleanly aligned with their fixed-width label column.
struct FocalRecordFormFieldRowView: View {
    let item: MTableFormFieldItem
    let onDraftChange: (String) -> Void
    let onCommit: () -> Void
    let onAction: (MTableFormEntityAction) -> Void
    var contacts: [FocalContactPickerItem] = []
    var onCreateContact: ((String) async -> FocalContactPickerItem?)? = nil
    var onJumpToContact: ((RowID?, String?, ColumnID) -> Void)? = nil
    var onManageContacts: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(item.column.name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 84, alignment: .leading)
                editorControl
                if let badge = item.baselineBadge {
                    let toneColor: Color = switch badge.tone {
                    case .delayed: .red
                    case .ahead: .teal
                    case .changed: .orange
                    case .added: .green
                    }
                    Text(badge.text)
                        .font(.caption2.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(toneColor)
                        .background(toneColor.opacity(0.14), in: Capsule())
                        .help(badge.tooltip)
                }
            }
            if !item.entityActions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(item.entityActions) { chip in
                            Button { onAction(chip.action) } label: {
                                Label(chip.title, systemImage: chip.systemImage)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var editorControl: some View {
        if item.isReadOnly {
            Text(item.valueText.isEmpty ? "—" : item.valueText)
                .font(.body).foregroundStyle(.primary).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if FocalMTableColumns.peopleSingleColumns.contains(item.column.id)
                    || FocalMTableColumns.peopleMultiColumns.contains(item.column.id) {
            FocalRecordFormPeoplePickerView(
                columnID: item.column.id,
                isMultiSelect: FocalMTableColumns.peopleMultiColumns.contains(item.column.id),
                rawValue: item.valueText,
                contacts: contacts,
                onCommitValue: { updated in onDraftChange(updated); onCommit() },
                onCreateContact: onCreateContact,
                onJumpToContact: onJumpToContact,
                onManageContacts: onManageContacts
            )
        } else if let ext = ExtendedFieldTypeID(fieldTypeID: item.column.typeID) {
            switch ext {
            case .dateTime: dateControl(includeTime: true)
            case .progress: progressControl
            case .duration: durationControl
            default: plainTextField
            }
        } else {
            switch item.column.typeID {
            case .checkbox:
                Toggle(isOn: checkboxBinding) { EmptyView() }
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            case .singleSelect where !item.column.options.isEmpty:
                Picker("", selection: textBinding) {
                    Text("未设置").tag("")
                    ForEach(item.column.options, id: \.id) { Text($0.label).tag($0.id) }
                }
                .labelsHidden()
                .onChange(of: item.valueText) { _, _ in onCommit() }
            case .multiSelect where !item.column.options.isEmpty:
                multiSelectControl
            case .date: dateControl(includeTime: false)
            case .integer: numericField(allowDecimal: false)
            case .decimal: numericField(allowDecimal: true)
            default: plainTextField
            }
        }
    }

    private var plainTextField: some View {
        TextField("", text: textBinding, prompt: Text(item.column.isPrimary ? "输入任务标题" : "未填写"))
            .labelsHidden().textFieldStyle(.plain)
            .onSubmit(onCommit)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func numericField(allowDecimal: Bool) -> some View {
        TextField("", text: Binding(
            get: { item.valueText },
            set: { onDraftChange(MTableFormFieldControlCodec.sanitizeNumericInput($0, allowDecimal: allowDecimal)) }
        ), prompt: Text("0"))
        .labelsHidden().textFieldStyle(.plain).monospacedDigit()
        .onSubmit(onCommit)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dateControl(includeTime: Bool) -> some View {
        let pattern = item.column.dateFormatPattern
        let parsed = MTableFormFieldControlCodec.parseDate(from: item.valueText, includeTime: includeTime)
        return HStack(spacing: 6) {
            if let current = parsed {
                DatePicker("", selection: Binding(
                    get: { current },
                    set: { next in
                        onDraftChange(MTableFormFieldControlCodec.formatDate(next, includeTime: includeTime, pattern: pattern))
                        onCommit()
                    }
                ), displayedComponents: includeTime ? [.date, .hourAndMinute] : [.date])
                .labelsHidden()
            } else {
                Text("未设置").font(.subheadline).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            Button("今天") {
                onDraftChange(MTableFormFieldControlCodec.formatDate(Date(), includeTime: includeTime, pattern: pattern))
                onCommit()
            }.buttonStyle(.bordered).controlSize(.mini)
            if parsed != nil {
                Button("清空") { onDraftChange(""); onCommit() }
                    .buttonStyle(.bordered).controlSize(.mini)
            }
        }
    }

    private var progressControl: some View {
        let pct = MTableFormFieldControlCodec.parseProgressPercent(from: item.valueText) ?? 0
        return HStack(spacing: 8) {
            Slider(value: Binding(
                get: { pct },
                set: { onDraftChange(MTableFormFieldControlCodec.formatProgressPercent($0)) }
            ), in: 0...100, step: 1) { editing in
                if !editing { onCommit() }
            }
            Text("\(Int(pct.rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
        }
    }

    private var durationControl: some View {
        let mins = MTableFormFieldControlCodec.parseDurationMinutes(from: item.valueText)
        let display = mins.map(MTableFormFieldControlCodec.formatDurationInputText) ?? item.valueText
        return HStack(spacing: 4) {
            TextField("", text: Binding(
                get: { display },
                set: { raw in
                    let clean = MTableFormFieldControlCodec.sanitizeNumericInput(raw, allowDecimal: true)
                    onDraftChange(clean.isEmpty ? "" : "\(clean)m")
                }
            ), prompt: Text("0"))
            .labelsHidden().textFieldStyle(.plain).monospacedDigit()
            .onSubmit(onCommit)
            Text("m").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var multiSelectControl: some View {
        let selected = Set(MTableFormFieldControlCodec.parseMultiSelectIDs(from: item.valueText))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(item.column.options, id: \.id) { opt in
                    let isOn = selected.contains(opt.id)
                    Button {
                        onDraftChange(MTableFormFieldControlCodec.toggleMultiSelectID(opt.id, in: item.valueText, orderedOptions: item.column.options))
                        onCommit()
                    } label: {
                        Text(opt.label).font(.caption.weight(isOn ? .semibold : .regular))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isOn ? .accentColor : .secondary.opacity(0.2))
                    .foregroundStyle(isOn ? .white : .primary)
                    .controlSize(.mini)
                }
            }
        }
    }

    private var textBinding: Binding<String> {
        Binding(get: { item.valueText }, set: { onDraftChange($0) })
    }

    private var checkboxBinding: Binding<Bool> {
        Binding(
            get: { ["true", "1", "yes"].contains(item.valueText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) },
            set: { onDraftChange($0 ? "true" : "false"); onCommit() }
        )
    }
}
