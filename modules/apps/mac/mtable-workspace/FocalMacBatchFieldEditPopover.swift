#if os(macOS)
import FocalDesign
import FocalVaultBridge
import MTableKernel
import SwiftUI

/// Supported batch-editable columns exposed in the contextual multi-row edit popover.
enum FocalBatchEditableField: String, CaseIterable, Identifiable {
    case status
    case priority
    case parentID
    case milestone
    case section
    case owner
    case tags
    case sched
    case due

    var id: String { rawValue }

    var label: String {
        switch self {
        case .status: return "状态"
        case .priority: return "优先级"
        case .parentID: return "父任务"
        case .milestone: return "里程碑"
        case .section: return "分组"
        case .owner: return "负责人"
        case .tags: return "标签"
        case .sched: return "排期"
        case .due: return "截止"
        }
    }

    var columnID: ColumnID {
        switch self {
        case .status: return FocalMTableColumns.status
        case .priority: return FocalMTableColumns.priority
        case .parentID: return FocalMTableColumns.parentID
        case .milestone: return FocalMTableColumns.milestone
        case .section: return FocalMTableColumns.section
        case .owner: return FocalMTableColumns.owner
        case .tags: return FocalMTableColumns.tags
        case .sched: return FocalMTableColumns.sched
        case .due: return FocalMTableColumns.due
        }
    }
}

/// Native popover allowing batch assignment or clearing of one task field across all selected rows.
struct FocalMacBatchFieldEditPopover: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Binding var isPresented: Bool

    @State private var field: FocalBatchEditableField = .status
    @State private var selectedOption: String = ""
    @State private var textValue: String = ""
    @State private var selectedParentToken: String = ""
    @State private var pickedDate: Date = Date()

    private static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()

    private var schemaLookup: [ColumnID: ColumnDefinition] {
        Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
    }

    private var parentCandidates: [FocalTaskReferencePickerModel.Candidate] {
        let selectedSet = controller.selectedRowIDs
        guard let first = selectedSet.first else {
            return FocalTaskReferencePickerModel.buildCandidates(rows: controller.baseRows, excludingRowID: RowID("__none__"), excludeDescendants: false)
        }
        var allowed = Set(
            FocalTaskReferencePickerModel.buildCandidates(rows: controller.baseRows, excludingRowID: first, excludeDescendants: true)
                .map(\.rowID)
        )
        for rid in selectedSet.dropFirst() {
            let nextAllowed = Set(
                FocalTaskReferencePickerModel.buildCandidates(rows: controller.baseRows, excludingRowID: rid, excludeDescendants: true)
                    .map(\.rowID)
            )
            allowed.formIntersection(nextAllowed)
        }
        return FocalTaskReferencePickerModel.buildCandidates(rows: controller.baseRows, excludingRowID: first, excludeDescendants: true)
            .filter { allowed.contains($0.rowID) }
    }

    var body: some View {
        let count = controller.orderedSelectedRowIDs.count
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("批量修改字段")
                    .font(FocalTypography.caption.weight(.semibold))
                Spacer()
                Text("已选 \(count) 条")
                    .font(FocalTypography.caption.monospacedDigit())
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }

            Picker("目标字段", selection: $field) {
                ForEach(FocalBatchEditableField.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: field) { _, next in
                syncDefaultInput(for: next)
            }

            fieldValueEditor

            Divider()

            HStack(spacing: 8) {
                Button("清空该字段") {
                    Task {
                        await controller.batchUpdateField(columnID: field.columnID, value: nil)
                        isPresented = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("取消") { isPresented = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button("应用到 \(count) 条") {
                    applyCurrentValue()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(count == 0)
            }
        }
        .padding(14)
        .frame(width: 320)
        .onAppear { syncDefaultInput(for: field) }
    }

    @ViewBuilder
    private var fieldValueEditor: some View {
        switch field {
        case .status, .priority:
            let options = schemaLookup[field.columnID]?.options.map(\.label) ?? []
            Picker("新值", selection: $selectedOption) {
                ForEach(options, id: \.self) { opt in
                    Text(opt).tag(opt)
                }
            }
            .pickerStyle(.menu)
        case .parentID:
            Picker("目标父任务", selection: $selectedParentToken) {
                Text("无父任务（移至顶层）").tag("")
                ForEach(parentCandidates, id: \.storageID) { candidate in
                    let indent = String(repeating: "  ", count: candidate.depth)
                    Text("\(indent)\(candidate.displayTitle) (\(candidate.storageID))").tag(candidate.storageID)
                }
            }
            .pickerStyle(.menu)
            Text("已排除已选任务及其子孙节点以防止成环")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
        case .milestone, .section, .owner, .tags:
            TextField(field == .tags ? "多个标签用逗号分隔…" : "输入新\(field.label)…", text: $textValue)
                .textFieldStyle(.roundedBorder)
        case .sched, .due:
            DatePicker("选择日期", selection: $pickedDate, displayedComponents: .date)
                .datePickerStyle(.compact)
        }
    }

    private func syncDefaultInput(for next: FocalBatchEditableField) {
        if next == .status || next == .priority {
            let options = schemaLookup[next.columnID]?.options.map(\.label) ?? []
            if !options.contains(selectedOption) {
                selectedOption = options.first ?? ""
            }
        }
    }

    private func applyCurrentValue() {
        let value: String?
        switch field {
        case .status, .priority:
            value = selectedOption.isEmpty ? nil : selectedOption
        case .parentID:
            value = selectedParentToken.isEmpty ? nil : selectedParentToken
        case .milestone, .section, .owner, .tags:
            let trimmed = textValue.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.isEmpty ? nil : trimmed
        case .sched, .due:
            value = Self.dateFormatter.string(from: pickedDate)
        }
        Task {
            await controller.batchUpdateField(columnID: field.columnID, value: value)
            isPresented = false
        }
    }
}
#endif
