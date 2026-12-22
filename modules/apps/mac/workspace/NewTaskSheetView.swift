#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Modal creation sheet creating a Path C single-task `<slug>--<id>.md` file with Undo support.
struct NewTaskSheetView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var targetPath: String = "inbox"
    @State private var availablePaths: [String] = ["inbox"]
    @State private var selectedParentID: AnchorID? = nil
    @State private var status: TaskStatus = .todo
    @State private var priority: Priority? = nil
    @State private var dueText: String = ""
    @State private var estText: String = ""
    @State private var tagsText: String = ""
    @State private var bodyMarkdown: String = ""
    @State private var isSubmitting: Bool = false
    @FocusState private var titleFocused: Bool

    private var candidateParents: [TaskNode] {
        coordinator.snapshot?.tasks ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(selectedParentID == nil ? "新建任务" : "新建子任务", systemImage: "plus.circle.fill")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Spacer()
                Text("⌘N")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }

            Form {
                TextField("任务标题（必填）", text: $title)
                    .focused($titleFocused)
                    .onSubmit { submit() }

                Picker("目标项目目录", selection: $targetPath) {
                    ForEach(availablePaths, id: \.self) { path in
                        Text(path == "inbox" ? "inbox（收件箱）" : path).tag(path)
                    }
                }

                Picker("父任务（可选）", selection: $selectedParentID) {
                    Text("无（顶级任务）").tag(AnchorID?.none)
                    ForEach(candidateParents) { task in
                        Text(task.title).tag(AnchorID?.some(task.anchorID))
                    }
                }

                Picker("状态", selection: $status) {
                    Text("待办 [ ]").tag(TaskStatus.todo)
                    Text("进行中 [-]").tag(TaskStatus.doing)
                    Text("阻塞 [!]").tag(TaskStatus.blocked)
                    Text("已完成 [x]").tag(TaskStatus.done)
                    Text("已取消 [~]").tag(TaskStatus.canceled)
                }

                Picker("优先级", selection: $priority) {
                    Text("无").tag(Priority?.none)
                    ForEach(Priority.allCases, id: \.self) { p in
                        Text(p.dslToken).tag(Priority?.some(p))
                    }
                }

                TextField("截止日期 (YYYY-MM-DD)", text: $dueText)
                TextField("预估工时（分钟，可选）", text: $estText)
                TextField("标签（空格或逗号分隔）", text: $tagsText)

                VStack(alignment: .leading, spacing: 4) {
                    Text("初始 Markdown 正文（可选）")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    TextEditor(text: $bodyMarkdown)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 90)
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("将创建 \(targetPath)/<slug>--<id>.md")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    .lineLimit(1)
                Spacer()
                Button("取消") {
                    coordinator.dismissCreateTask()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("创建单任务文件") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
            }
        }
        .padding(18)
        .frame(width: 480)
        .task {
            let preferred = coordinator.createTaskDefaultProjectPath ?? coordinator.selectedProjectPath ?? "inbox"
            let projectPaths = coordinator.flattenedProjectPaths()
            let fetched = await coordinator.availableMarkdownPaths()
            let merged = Array(Set(projectPaths + fetched + [preferred])).sorted()
            availablePaths = merged.isEmpty ? ["inbox"] : merged
            targetPath = availablePaths.contains(preferred) ? preferred : (availablePaths.first ?? "inbox")
            selectedParentID = coordinator.createTaskDefaultParentAnchorID
            titleFocused = true
        }
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        let due = dueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let est = Int(estText.trimmingCharacters(in: .whitespacesAndNewlines))
        let tags = tagsText
            .split { $0 == " " || $0 == "," || $0 == "，" }
            .map(String.init)
        let draft = TaskCreateDraft(
            title: trimmedTitle,
            status: status,
            priority: priority,
            due: due.isEmpty ? nil : due,
            estimatedMinutes: est,
            tags: tags,
            projectPath: targetPath,
            parentAnchorID: selectedParentID,
            bodyMarkdown: bodyMarkdown
        )
        Task {
            let created = await coordinator.createTask(draft)
            isSubmitting = false
            if created != nil {
                coordinator.dismissCreateTask()
                dismiss()
            }
        }
    }
}
#endif
