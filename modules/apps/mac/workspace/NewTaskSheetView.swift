#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Modal creation sheet appending a canonical Markdown task (default `inbox.md`) with Undo support.
struct NewTaskSheetView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var targetPath: String = "inbox.md"
    @State private var availablePaths: [String] = ["inbox.md"]
    @State private var status: TaskStatus = .todo
    @State private var priority: Priority? = nil
    @State private var dueText: String = ""
    @State private var estText: String = ""
    @State private var tagsText: String = ""
    @State private var isSubmitting: Bool = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("新建任务", systemImage: "plus.circle.fill")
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

                Picker("目标文件", selection: $targetPath) {
                    ForEach(availablePaths, id: \.self) { path in
                        Text(path).tag(path)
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
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") {
                    coordinator.dismissCreateTask()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("创建并写回 .md") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
            }
        }
        .padding(18)
        .frame(width: 440)
        .task {
            let paths = await coordinator.availableMarkdownPaths()
            availablePaths = paths.isEmpty ? ["inbox.md"] : paths
            if !availablePaths.contains(targetPath) {
                targetPath = availablePaths.first ?? "inbox.md"
            }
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
            relativeFilePath: targetPath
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
