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
    @State private var isMgmtExpanded: Bool = false
    @State private var codeText: String = ""
    @State private var taskType: TaskKindType? = nil
    @State private var ownerText: String = ""
    @State private var milestoneText: String = ""
    @State private var progressText: String = ""
    @State private var risk: RiskLevel? = nil
    @State private var startText: String = ""
    @State private var summaryText: String = ""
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

                DisclosureGroup("管理属性（可选）", isExpanded: $isMgmtExpanded) {
                    TextField("编码（如 T-101）", text: $codeText)
                    Picker("类型", selection: $taskType) {
                        Text("无").tag(TaskKindType?.none)
                        ForEach(TaskKindType.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(TaskKindType?.some(kind))
                        }
                    }
                    TextField("负责人", text: $ownerText)
                    TextField("里程碑（如 M1）", text: $milestoneText)
                    TextField("进度（0-100）", text: $progressText)
                    Picker("风险", selection: $risk) {
                        Text("无").tag(RiskLevel?.none)
                        ForEach(RiskLevel.allCases, id: \.self) { level in
                            Text(level.rawValue).tag(RiskLevel?.some(level))
                        }
                    }
                    TextField("开始日期 (YYYY-MM-DD)", text: $startText)
                    TextField("摘要", text: $summaryText)
                    if let mgmtValidationMessage {
                        Text(mgmtValidationMessage)
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.statusBlocked.color)
                    }
                }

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
                Text(willCreateLightweightTodo
                     ? "将直接写入 focal.mtable（0 空 .md）"
                     : "将创建 \(targetPath)/<slug>--<id>.md 并同步纳管")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    .lineLimit(1)
                Spacer()
                Button("取消") {
                    coordinator.dismissCreateTask()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(willCreateLightweightTodo ? "创建轻量待办" : "创建单任务文件") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(
                    title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || mgmtValidationMessage != nil
                    || isSubmitting
                )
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

    private var mgmtValidationMessage: String? {
        let trimmed = progressText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, Int(trimmed) == nil {
            return "进度需为 0-100 整数"
        }
        return nil
    }

    private func buildManagementPatch() -> TaskManagementPatch {
        func nonEmpty(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let progressVal = nonEmpty(progressText).flatMap(Int.init)
        return TaskManagementPatch(
            newCode: nonEmpty(codeText),
            newType: taskType,
            newProgress: progressVal,
            newStart: nonEmpty(startText),
            newOwner: nonEmpty(ownerText),
            newMilestone: nonEmpty(milestoneText),
            newSummary: nonEmpty(summaryText),
            newRisk: risk
        )
    }

    private var willCreateLightweightTodo: Bool {
        let tags = tagsText
            .split { $0 == " " || $0 == "," || $0 == "，" }
            .map(String.init)
        let probeDraft = TaskCreateDraft(
            title: title,
            status: status,
            priority: priority,
            due: dueText.isEmpty ? nil : dueText,
            tags: tags,
            projectPath: targetPath,
            parentAnchorID: selectedParentID,
            bodyMarkdown: bodyMarkdown
        )
        return FocalMacVaultCaptureBridge.canStoreLightweight(
            draft: probeDraft,
            managementPatch: buildManagementPatch()
        )
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, mgmtValidationMessage == nil, !isSubmitting else { return }
        guard let repoPath = coordinator.activeSpace?.repoPath else { return }
        isSubmitting = true
        let due = dueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let est = Int(estText.trimmingCharacters(in: .whitespacesAndNewlines))
        let tags = tagsText
            .split { $0 == " " || $0 == "," || $0 == "，" }
            .map(String.init)
        let mgmtPatch = buildManagementPatch()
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
        let vaultURL = URL(fileURLWithPath: repoPath, isDirectory: true).standardizedFileURL
        Task {
            do {
                let outcome = try await FocalMacVaultCaptureBridge.shared.createTaskFromSheet(
                    draft: draft,
                    managementPatch: mgmtPatch,
                    vaultRootURL: vaultURL,
                    coordinator: coordinator
                )
                isSubmitting = false
                if outcome != nil {
                    coordinator.dismissCreateTask()
                    dismiss()
                }
            } catch {
                isSubmitting = false
                coordinator.errorBannerMessage = "创建任务失败：\(error.localizedDescription)"
            }
        }
    }
}
#endif
