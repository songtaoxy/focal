import FocalVaultBridge
import Foundation
import MTableFormUI
import MTableKernel
import SwiftUI
import VellumDesign
import VellumLite

/// Unified cross-platform single-record form sheet shared by macOS inspector and iOS detail presentation.
/// Zero AppKit/UIKit dependency: renders grouped `MTableRecordFormModel` fields directly under a single
/// Chinese status header (eliminating duplicate English status bar) plus the `VellumLitePaperView` slot.
struct FocalRecordFormSheet: View {
    @ObservedObject var bridge: FocalRecordFormSessionBridge
    var paperTheme: PaperTheme = .baici
    var showModeSwitcher: Bool = true
    var onCopyText: ((String) -> Void)?
    var onOpenFileURL: ((URL) -> Void)?
    var onRevealFileURL: ((URL) -> Void)? = nil
    var onDone: (() -> Void)?
    var baselineBadge: FocalBaselineRowBadge? = nil
    var baselineTitle: String? = nil

    @Environment(\.openURL) private var openURL
    @State private var localActionHint: String?

    var body: some View {
        VStack(spacing: 0) {
            topActionBar
            if let banner = activeBanner {
                HStack(spacing: 6) {
                    Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    Text(banner.text).lineLimit(1)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(banner.isError ? .red : .secondary)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background((banner.isError ? Color.red : Color.secondary).opacity(0.08))
            }
            Divider()
            formContent
        }
    }

    private var activeBanner: (text: String, isError: Bool)? {
        if let err = bridge.lastError, !err.isEmpty { return (err, true) }
        if let hint = localActionHint, !hint.isEmpty { return (hint, false) }
        if let note = bridge.lastSyncBanner, !note.isEmpty { return (note, false) }
        return nil
    }

    private var topActionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(bridge.primaryTitle).font(.headline).lineLimit(1)
                if let model = bridge.formModel {
                    if model.isReadOnly {
                        headerStatePill("只读", tint: .secondary)
                    } else if model.hasDirtyChanges {
                        headerStatePill("未保存 \(model.dirtyColumnIDs.count)", tint: .orange)
                    }
                }
                Spacer(minLength: 4)
                if showModeSwitcher {
                    Picker("模式", selection: Binding(get: { bridge.profile }, set: { bridge.switchProfile($0) })) {
                        ForEach(FocalRecordFormProfile.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 132)
                }
                if let onDone {
                    Button("完成") { Task { await bridge.commitDirtyAndSync(); onDone() } }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FocalRecordFormStatusOption.allCases) { option in
                        let selected = bridge.currentStatus == option
                        Button { Task { await bridge.selectStatus(option) } } label: {
                            Label(option.label, systemImage: option.systemImage)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(selected ? statusTint(option) : .secondary.opacity(0.22))
                        .foregroundStyle(selected ? .white : .primary)
                        .controlSize(.small)
                    }
                    if bridge.isSyncingBack { ProgressView().controlSize(.small).padding(.leading, 4) }
                }
            }
            if let baselineBadge {
                FocalBaselineBadgeView(badge: baselineBadge, baselineTitle: baselineTitle)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func headerStatePill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    @ViewBuilder
    private var formContent: some View {
        if bridge.isLoading && bridge.formModel == nil {
            ProgressView("正在加载记录…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let model = bridge.formModel {
            Form {
                ForEach(groupedSections(for: model), id: \.group) { section in
                    Section {
                        ForEach(section.items) { item in
                            FocalRecordFormFieldRowView(
                                item: item,
                                onDraftChange: { model.updateDraftValue($0, for: item.column.id) },
                                onCommit: { Task { await model.commitField(item.column.id) } },
                                onAction: handleEntityAction
                            )
                        }
                    } header: {
                        Label(section.group.title, systemImage: section.group.systemImage)
                    }
                }
                Section { sourceEditorSlot }
                if let error = model.lastCommitError, !error.isEmpty {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView("未选择记录", systemImage: "doc.text", description: Text("请从列表中选择一条任务以查看详情。"))
        }
    }

    private func groupedSections(for model: MTableRecordFormModel) -> [(group: MTableFormFieldGroup, items: [MTableFormFieldItem])] {
        var buckets: [MTableFormFieldGroup: [MTableFormFieldItem]] = [:]
        for item in model.fields where item.column.id != FocalMTableColumns.status {
            buckets[item.group, default: []].append(item)
        }
        return MTableFormFieldGroup.allCases.compactMap { group in
            guard let items = buckets[group], !items.isEmpty else { return nil }
            return (group: group, items: items)
        }
    }

    @ViewBuilder
    private var sourceEditorSlot: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("正文原文（自动隐藏 YAML 头）", systemImage: "doc.plaintext").font(.subheadline.weight(.semibold))
                Spacer()
                if bridge.sourceState.canEditBody {
                    if bridge.isBodyDirty {
                        Button("保存正文") { _ = bridge.saveBodyPreservingFrontmatter() }
                            .buttonStyle(.bordered).controlSize(.mini)
                    } else {
                        Text(bridge.sourceState.fileNameHint).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            switch bridge.sourceState {
            case .ready:
                VellumLitePaperView(
                    session: $bridge.bodySession, theme: paperTheme, typography: .standard,
                    isEditable: true, horizontalPadding: 14, verticalPadding: 12,
                    onCommit: bridge.handleBodyCommit
                )
                .frame(minHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1))
            case .icloudDownloading(let expectedURL, _):
                placeholderCard(icon: "icloud.and.arrow.down", title: "原文云端同步中", detail: "\(expectedURL.lastPathComponent) 正在从 iCloud 下载，完成后自动热加载。", showsSpinner: true, actionTitle: "重新检测") {
                    Task { await bridge.refreshSourceState(reloadBody: true) }
                }
            case .headless:
                placeholderCard(icon: "note.text.badge.plus", title: "轻量记录（无关联 .md 原文）", detail: "需要长正文时可懒创建 Markdown 原文并自动写入 YAML 头。", showsSpinner: false, actionTitle: "创建原文 .md") {
                    Task { _ = await bridge.ensureSourceMarkdownFile() }
                }
            case .missing(let expectedURL):
                placeholderCard(icon: "doc.badge.ellipsis", title: "暂未找到原文文件", detail: expectedURL.lastPathComponent, showsSpinner: false, actionTitle: "创建原文 .md") {
                    Task { _ = await bridge.ensureSourceMarkdownFile() }
                }
            case .rejectedPathEscape(let rawPath):
                placeholderCard(icon: "lock.shield", title: "已拦截越界路径", detail: rawPath, showsSpinner: false, actionTitle: "重新检测") {
                    Task { await bridge.refreshSourceState(reloadBody: true) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func placeholderCard(icon: String, title: String, detail: String, showsSpinner: Bool, actionTitle: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if showsSpinner { ProgressView().controlSize(.small) } else { Image(systemName: icon).foregroundStyle(.secondary) }
                Text(title).font(.subheadline.weight(.medium))
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Button(actionTitle, action: action).buttonStyle(.bordered).controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func handleEntityAction(_ action: MTableFormEntityAction) {
        switch FocalRecordFormEntityActionHelper.resolve(action, recordID: bridge.rowID?.rawValue, vaultRootURL: bridge.vaultRootURL) {
        case .openURL(let url): openURL(url)
        case .openFile(let url): if let onOpenFileURL { onOpenFileURL(url) } else { openURL(url) }
        case .revealFile(let url): if let onRevealFileURL { onRevealFileURL(url) } else { openURL(url.deletingLastPathComponent()) }
        case .copy(let text): onCopyText?(text); localActionHint = "已复制：\(text)"
        case .icloudPending(let url): localActionHint = "文件云端同步中：\(url.lastPathComponent)"
        case .unavailable(let reason): localActionHint = reason
        }
    }

    private func statusTint(_ option: FocalRecordFormStatusOption) -> Color {
        switch option {
        case .todo: return .gray
        case .doing: return .blue
        case .blocked: return .orange
        case .done: return .green
        case .canceled: return .red
        }
    }
}

/// Cross-platform field row replacing `MTableRecordFormView`'s embedded header/row stack so that
/// empty placeholders (including title) stay cleanly aligned with their fixed-width label column.
private struct FocalRecordFormFieldRowView: View {
    let item: MTableFormFieldItem
    let onDraftChange: (String) -> Void
    let onCommit: () -> Void
    let onAction: (MTableFormEntityAction) -> Void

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
