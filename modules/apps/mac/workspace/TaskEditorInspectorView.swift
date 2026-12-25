#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Right-side inspector editing a selected task's Frontmatter, hierarchy, and Markdown body.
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
    @State private var projectDraft: String = "inbox"
    @State private var parentDraft: AnchorID? = nil
    @State private var confirmRemove: Bool = false

    private var candidateParents: [TaskNode] {
        (coordinator.snapshot?.tasks ?? []).filter { $0.anchorID != anchorID }
    }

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
        .frame(width: 310)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        .onAppear { syncDrafts(from: task) }
        .onChange(of: anchorID) { _, _ in syncDrafts(from: coordinator.taskNode(for: anchorID)) }
        .onChange(of: task) { _, updated in syncDrafts(from: updated) }
        .confirmationDialog("确认移除该任务文件？可通过 ⌘Z 撤销。", isPresented: $confirmRemove) {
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
                Text(task.map { "\($0.projectPath)  \($0.anchorID.markdownToken)" } ?? anchorID.markdownToken)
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
        let projectOptions = Array(Set(coordinator.flattenedProjectPaths() + [projectDraft])).sorted()
        return ScrollView {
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
                labeledField("所属项目目录（移动子树）") {
                    HStack(spacing: 6) {
                        Picker("", selection: $projectDraft) {
                            ForEach(projectOptions, id: \.self) { path in
                                Text(path).tag(path)
                            }
                        }
                        .labelsHidden()
                        let currentProj = currentProjectPath(for: task)
                        if projectDraft != currentProj {
                            Button("移动") {
                                Task { _ = await coordinator.moveTaskToProject(anchorID: anchorID, projectPath: projectDraft) }
                            }
                            .font(FocalTypography.caption)
                        }
                    }
                }
                labeledField("父任务（层级关系）") {
                    HStack(spacing: 6) {
                        Picker("", selection: $parentDraft) {
                            Text("无（顶级任务）").tag(AnchorID?.none)
                            ForEach(candidateParents) { item in
                                Text(item.title).tag(AnchorID?.some(item.anchorID))
                            }
                        }
                        .labelsHidden()
                        if parentDraft != task.parentAnchorID {
                            Button("应用") {
                                Task { _ = await coordinator.reparentTask(anchorID: anchorID, newParent: parentDraft) }
                            }
                            .font(FocalTypography.caption)
                        }
                    }
                }
                labeledField("截止日期 (YYYY-MM-DD)") {
                    HStack(spacing: 6) {
                        TextField("例如 2026-12-31", text: $dueDraft).textFieldStyle(.roundedBorder)
                        if !dueDraft.isEmpty { Button("清除") { dueDraft = "" }.font(FocalTypography.caption) }
                    }
                }
                HStack(spacing: 8) {
                    labeledField("预估(分)") { TextField("est", text: $estDraft).textFieldStyle(.roundedBorder) }
                    labeledField("实际(分)") { TextField("act", text: $actDraft).textFieldStyle(.roundedBorder) }
                }
                labeledField("标签（空格或逗号分隔）") {
                    TextField("@work @urgent", text: $tagsDraft).textFieldStyle(.roundedBorder)
                }
                TaskEditorManagementSection(coordinator: coordinator, anchorID: anchorID, task: task)
                TaskBodyEditorSection(coordinator: coordinator, anchorID: anchorID)
            }
        }
    }

    private func actionButtons(task: TaskNode) -> some View {
        VStack(spacing: 8) {
            Button { saveChanges(original: task) } label: {
                Label("保存并写回 .md", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)

            Button { coordinator.presentCreateSubtask(parentAnchorID: anchorID) } label: {
                Label("新建子任务", systemImage: "arrow.turn.down.right").frame(maxWidth: .infinity)
            }

            HStack(spacing: 8) {
                Button { Task { _ = await coordinator.archiveTask(anchorID: anchorID) } } label: {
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

    private func currentProjectPath(for task: TaskNode) -> String {
        let inferred = TaskFrontmatterCodec.inferProjectPath(fromFilePath: task.projectPath)
        let norm = ProjectNode.normalizePath(inferred)
        return norm.isEmpty ? "inbox" : norm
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
        projectDraft = currentProjectPath(for: task)
        parentDraft = task.parentAnchorID
    }

    private func saveChanges(original task: TaskNode) {
        let trimmedTitle = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDue = dueDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let estVal = Int(estDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        let actVal = Int(actDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedTags = tagsDraft.split { $0 == " " || $0 == "," || $0 == "，" }.map(String.init)
        let patch = TaskLinePatch(
            anchorID: anchorID,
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
