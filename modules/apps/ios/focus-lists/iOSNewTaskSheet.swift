#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Lightweight mobile sheet for creating a Path C task directly inside `inbox/` or the selected project.
struct iOSNewTaskSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var priority: Priority? = nil
    @State private var tagsText: String = ""
    @State private var dueText: String = ""
    @State private var bodyMarkdown: String = ""
    @State private var isSaving = false

    private var targetProjectPath: String {
        let raw = coordinator.createTaskDefaultProjectPath ?? coordinator.selectedProjectPath ?? "inbox"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "inbox" : trimmed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务内容") {
                    TextField("任务标题", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                    Picker("优先级", selection: $priority) {
                        Text("无").tag(Priority?.none)
                        Text("P0").tag(Priority?.some(.p0))
                        Text("P1").tag(Priority?.some(.p1))
                        Text("P2").tag(Priority?.some(.p2))
                        Text("P3").tag(Priority?.some(.p3))
                    }
                    TextField("截止日期 (YYYY-MM-DD)", text: $dueText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("标签（空格或逗号分隔，如 #work）", text: $tagsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("目标位置") {
                    LabeledContent("目录", value: targetProjectPath)
                }

                Section("备注") {
                    TextEditor(text: $bodyMarkdown)
                        .frame(minHeight: 110)
                }
            }
            .navigationTitle("新建任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        coordinator.dismissCreateTask()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "创建") {
                        Task { await submit() }
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if title.isEmpty, let draft = coordinator.consumePendingCaptureDraft() {
                    let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        let lines = clean.split(separator: "\n", omittingEmptySubsequences: true)
                        title = String(lines.first ?? "")
                        if lines.count > 1 && bodyMarkdown.isEmpty {
                            bodyMarkdown = lines.dropFirst().joined(separator: "\n")
                        }
                    }
                }
            }
        }
    }

    private func submit() async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        isSaving = true
        defer { isSaving = false }

        let parsedTags = tagsText
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\t" })
            .map { raw -> String in
                let token = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
                if token.isEmpty { return "" }
                return token.hasPrefix("#") ? token : "#\(token)"
            }
            .filter { !$0.isEmpty }

        let cleanDue = dueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = TaskCreateDraft(
            title: cleanTitle,
            status: .todo,
            priority: priority,
            due: cleanDue.isEmpty ? nil : cleanDue,
            tags: parsedTags,
            projectPath: targetProjectPath,
            parentAnchorID: coordinator.createTaskDefaultParentAnchorID,
            bodyMarkdown: bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if await coordinator.createTask(draft) != nil {
            FocalHaptics.play(.statusDone)
            coordinator.dismissCreateTask()
            dismiss()
        }
    }
}
#endif
