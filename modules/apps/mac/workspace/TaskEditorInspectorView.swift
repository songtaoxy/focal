#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Right-side inspector editing a selected task's attributes and writing back losslessly to `.md`.
struct TaskEditorInspectorView: View {
    @ObservedObject var coordinator: AppCoordinator
    let anchorID: AnchorID
    @Environment(\.colorScheme) private var colorScheme

    @State private var titleDraft: String = ""
    @State private var statusDraft: TaskStatus = .todo
    @State private var priorityDraft: Priority? = nil
    @State private var dueDraft: String = ""
    @State private var estDraft: String = ""
    @State private var actDraft: String = ""
    @State private var tagsDraft: String = ""
    @State private var confirmRemove: Bool = false

    var body: some View {
        let task = coordinator.taskNode(for: anchorID)
        VStack(alignment: .leading, spacing: 12) {
            header(task: task)
            Divider()
            if let task {
                editorForm(task: task)
                Divider()
                actionButtons(task: task)
            } else {
                Text("未找到对应任务，可能已被外部移除。")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
            }
        }
        .padding(14)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        .onAppear { syncDrafts(from: task) }
        .onChange(of: anchorID) { _, _ in syncDrafts(from: coordinator.taskNode(for: anchorID)) }
        .onChange(of: task) { _, updated in syncDrafts(from: updated) }
        .confirmationDialog("确认移除该任务行？可通过 ⌘Z 撤销。", isPresented: $confirmRemove) {
            Button("移除任务", role: .destructive) {
                Task { _ = await coordinator.removeTask(anchorID: anchorID) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func header(task: TaskNode?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("任务检查器")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Text(task.map { "\($0.projectPath):\($0.lineNumber)  \($0.anchorID.markdownToken)" } ?? anchorID.markdownToken)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                coordinator.dismissTaskEditor()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .buttonStyle(.plain)
            .help("关闭检查器")
        }
    }

    private func editorForm(task: TaskNode) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                labeledField("标题") {
                    TextField("任务标题", text: $titleDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { saveChanges(original: task) }
                }
                labeledField("状态") {
                    Picker("", selection: $statusDraft) {
                        Text("待办").tag(TaskStatus.todo)
                        Text("进行中").tag(TaskStatus.doing)
                        Text("阻塞").tag(TaskStatus.blocked)
                        Text("完成").tag(TaskStatus.done)
                        Text("取消").tag(TaskStatus.canceled)
                    }
                    .labelsHidden()
                }
                labeledField("优先级") {
                    Picker("", selection: $priorityDraft) {
                        Text("无").tag(Priority?.none)
                        ForEach(Priority.allCases, id: \.self) { p in
                            Text(p.dslToken).tag(Priority?.some(p))
                        }
                    }
                    .labelsHidden()
                }
                labeledField("截止日期 (YYYY-MM-DD)") {
                    HStack(spacing: 6) {
                        TextField("例如 2026-12-31", text: $dueDraft)
                            .textFieldStyle(.roundedBorder)
                        if !dueDraft.isEmpty {
                            Button("清除") { dueDraft = "" }
                                .font(FocalTypography.caption)
                        }
                    }
                }
                HStack(spacing: 8) {
                    labeledField("预估(分)") {
                        TextField("est", text: $estDraft).textFieldStyle(.roundedBorder)
                    }
                    labeledField("实际(分)") {
                        TextField("act", text: $actDraft).textFieldStyle(.roundedBorder)
                    }
                }
                labeledField("标签（空格或逗号分隔）") {
                    TextField("@work @urgent", text: $tagsDraft)
                        .textFieldStyle(.roundedBorder)
                }
                TaskBodyEditorSection(coordinator: coordinator, anchorID: anchorID)
            }
        }
    }

    private func actionButtons(task: TaskNode) -> some View {
        VStack(spacing: 8) {
            Button {
                saveChanges(original: task)
            } label: {
                Label("保存并写回 .md", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)

            HStack(spacing: 8) {
                Button {
                    Task { _ = await coordinator.archiveTask(anchorID: anchorID) }
                } label: {
                    Label("归档", systemImage: "archivebox").frame(maxWidth: .infinity)
                }
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("移除", systemImage: "trash").frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 8) {
                Button {
                    Task { await coordinator.undo() }
                } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                }
                .disabled(!coordinator.canUndo)
                .keyboardShortcut("z", modifiers: .command)

                Button {
                    Task { await coordinator.redo() }
                } label: {
                    Label("重做", systemImage: "arrow.uturn.forward").frame(maxWidth: .infinity)
                }
                .disabled(!coordinator.canRedo)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            .controlSize(.small)
        }
    }

    private func labeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
            content()
        }
    }

    private func syncDrafts(from task: TaskNode?) {
        guard let task else { return }
        titleDraft = task.title
        statusDraft = task.status
        priorityDraft = task.meta.priority
        dueDraft = task.meta.due ?? ""
        estDraft = task.meta.estimatedMinutes.map(String.init) ?? ""
        actDraft = task.meta.actualMinutes.map(String.init) ?? ""
        tagsDraft = task.meta.tags.joined(separator: " ")
    }

    private func saveChanges(original task: TaskNode) {
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDue = dueDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let estVal = Int(estDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        let actVal = Int(actDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedTags = tagsDraft
            .split { $0 == " " || $0 == "," || $0 == "，" }
            .map { raw -> String in
                let s = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                return (s.hasPrefix("@") || s.hasPrefix("#")) ? s : "@\(s)"
            }
        let patch = TaskLinePatch(
            anchorID: task.anchorID,
            newStatus: statusDraft != task.status ? statusDraft : nil,
            newTitle: (!trimmedTitle.isEmpty && trimmedTitle != task.title) ? trimmedTitle : nil,
            newPriority: priorityDraft != task.meta.priority ? priorityDraft : nil,
            clearPriority: priorityDraft == nil && task.meta.priority != nil,
            newDue: (!trimmedDue.isEmpty && trimmedDue != task.meta.due) ? trimmedDue : nil,
            clearDue: trimmedDue.isEmpty && task.meta.due != nil,
            newEstimatedMinutes: estVal != task.meta.estimatedMinutes ? estVal : nil,
            clearEstimatedMinutes: estVal == nil && task.meta.estimatedMinutes != nil,
            newActualMinutes: actVal != task.meta.actualMinutes ? actVal : nil,
            clearActualMinutes: actVal == nil && task.meta.actualMinutes != nil,
            newTags: parsedTags != task.meta.tags ? parsedTags : nil
        )
        Task { _ = await coordinator.patchTask(patch, label: "编辑任务详情") }
    }
}
#endif
