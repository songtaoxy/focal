import SwiftUI
import DonutKit

/// Editable draft model for creating or updating a Focal user skill with `writeback` tag support.
struct FocalDonutSkillDraft: Identifiable {
    static let writebackTag = "writeback"

    let id = UUID()
    let isNew: Bool
    var skillID: String
    var name: String
    var description: String
    var preferredSlot: DonutSlot
    var isWritebackEnabled: Bool
    var extraTagsText: String
    var hostScopes: [DonutHostID]
    var triggers: [String]
    var instructions: String

    static func hasWritebackTag(_ tags: [String]) -> Bool {
        tags.contains { $0.caseInsensitiveCompare(writebackTag) == .orderedSame }
    }

    static func newDraft() -> FocalDonutSkillDraft {
        FocalDonutSkillDraft(
            isNew: true,
            skillID: "",
            name: "",
            description: "",
            preferredSlot: .balanced,
            isWritebackEnabled: false,
            extraTagsText: "",
            hostScopes: [.focal],
            triggers: [],
            instructions: ""
        )
    }

    init(
        isNew: Bool,
        skillID: String,
        name: String,
        description: String,
        preferredSlot: DonutSlot,
        isWritebackEnabled: Bool,
        extraTagsText: String,
        hostScopes: [DonutHostID],
        triggers: [String],
        instructions: String
    ) {
        self.isNew = isNew
        self.skillID = skillID
        self.name = name
        self.description = description
        self.preferredSlot = preferredSlot
        self.isWritebackEnabled = isWritebackEnabled
        self.extraTagsText = extraTagsText
        self.hostScopes = hostScopes
        self.triggers = triggers
        self.instructions = instructions
    }

    init(from skill: DonutSkill) {
        self.isNew = false
        self.skillID = skill.id
        self.name = skill.name
        self.description = skill.description
        self.preferredSlot = skill.preferredSlot
        self.isWritebackEnabled = Self.hasWritebackTag(skill.tags)
        self.extraTagsText = skill.tags
            .filter { $0.caseInsensitiveCompare(Self.writebackTag) != .orderedSame }
            .joined(separator: ", ")
        self.hostScopes = skill.hostScopes.isEmpty ? [.focal] : skill.hostScopes
        self.triggers = skill.triggers
        self.instructions = skill.instructions
    }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func buildSkill() -> DonutSkill {
        let resolvedID: String
        if isNew {
            let trimmedID = skillID.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedID = DonutSkillLibrary.slugifySkillID(trimmedID.isEmpty ? name : trimmedID)
        } else {
            resolvedID = skillID
        }

        var normalizedTags: [String] = []
        var seen: Set<String> = []
        for raw in extraTagsText.split(whereSeparator: { $0 == "," || $0 == "，" }) {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowered = tag.lowercased()
            guard !tag.isEmpty, lowered != Self.writebackTag, seen.insert(lowered).inserted else {
                continue
            }
            normalizedTags.append(tag)
        }
        if isWritebackEnabled {
            normalizedTags.append(Self.writebackTag)
        }

        return DonutSkill(
            id: resolvedID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            preferredSlot: preferredSlot,
            hostScopes: hostScopes.isEmpty ? [.focal] : hostScopes,
            tags: normalizedTags,
            triggers: triggers,
            instructions: instructions
        )
    }
}

/// Decoupled skill editor sheet using a scroll-disabled metadata `Form` and `DonutMarkdownEditorSheet` for body editing.
struct FocalDonutSkillEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: FocalDonutSkillDraft
    @State private var showBodyEditor = false
    let onSave: (DonutSkill) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(draft.isNew ? "新建用户技能" : "编辑用户技能")
                    .font(.headline)
                Text("技能保存在 Focal 独立技能目录；启用 writeback 标签后回复将挂载写回确认提案卡。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)

            Divider()

            Form {
                Section("基本信息") {
                    TextField("名称", text: $draft.name)
                    TextField("技能 ID（可选，自动生成）", text: $draft.skillID)
                        .disabled(!draft.isNew)
                    TextField("简介", text: $draft.description)
                    Picker("推荐槽位", selection: $draft.preferredSlot) {
                        ForEach(DonutSlot.allCases) { slot in
                            Text(slot.rawValue).tag(slot)
                        }
                    }
                }

                Section("标签与写回") {
                    Toggle("支持写回提案（writeback 标签）", isOn: $draft.isWritebackEnabled)
                    TextField("其他标签（逗号分隔）", text: $draft.extraTagsText)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("技能指令（Markdown）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                DonutMarkdownSummaryCard(
                    text: draft.instructions,
                    placeholder: "尚未编写技能指令，点击右侧按钮打开编辑器"
                )

                HStack {
                    Spacer()
                    Button("编辑正文…") {
                        showBodyEditor = true
                    }
                }
            }
            .padding(16)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    onSave(draft.buildSkill())
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave)
            }
            .padding(14)
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
        .sheet(isPresented: $showBodyEditor) {
            DonutMarkdownEditorSheet(
                title: draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "编辑技能指令"
                    : "编辑技能指令：\(draft.name)",
                subtitle: "独立全高 Markdown 编辑器，保存后更新当前技能草稿。",
                initialText: draft.instructions,
                onSave: { newText in
                    draft.instructions = newText
                }
            )
        }
    }
}
