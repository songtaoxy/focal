import SwiftUI
import UniformTypeIdentifiers
import DonutKit
#if canImport(AppKit)
import AppKit
#endif

/// Native grouped settings section partitioning built-in and isolated user skills with import/CRUD actions.
struct FocalDonutSkillsSettingsSection: View {
    @ObservedObject var store: FocalDonutStore

    @State private var showImporter = false
    @State private var editingDraft: FocalDonutSkillDraft?
    @State private var bodyEditingSkill: DonutSkill?
    @State private var previewSkill: DonutSkill?
    @State private var errorMessage: String?

    private var partition: DonutSkillsPartition {
        DonutSkillsPartition.partition(
            allSkills: store.skills,
            builtInIDs: store.assets.builtInSkillIDs
        )
    }

    private var importContentTypes: [UTType] {
        var types: [UTType] = [.folder, .plainText]
        if let md = UTType(filenameExtension: "md") {
            types.append(md)
        }
        return types
    }

    var body: some View {
        Form {
            builtInSection
            userSkillsSection
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: importContentTypes,
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .sheet(item: $editingDraft) { draft in
            FocalDonutSkillEditorSheet(draft: draft) { updatedSkill in
                saveSkill(updatedSkill)
            }
        }
        .sheet(item: $bodyEditingSkill) { skill in
            DonutMarkdownEditorSheet(
                title: "编辑技能正文：\(skill.name)",
                subtitle: "ID: \(skill.id) · 保存后立即同步至 Focal 技能库",
                initialText: skill.instructions,
                onSave: { newInstructions in
                    var updated = skill
                    updated.instructions = newInstructions
                    saveSkill(updated)
                }
            )
        }
        .sheet(item: $previewSkill) { skill in
            DonutMarkdownPreviewSheet(
                title: "内置技能：\(skill.name)",
                subtitle: "\(skill.id) · 推荐槽位：\(skill.preferredSlot.rawValue)",
                content: skill.instructions
            )
        }
        .task {
            store.reloadSkills(clearStatus: true)
        }
    }

    private var builtInSection: some View {
        Section("内置技能（只读）") {
            if partition.builtIn.isEmpty {
                Text("当前应用未提供内置技能")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(partition.builtIn) { skill in
                    VStack(alignment: .leading, spacing: 6) {
                        DonutSettingsLabeledRow(skill.name, subtitle: skill.description) {
                            HStack(spacing: 6) {
                                skillBadge("内置", tint: .secondary)
                                if FocalDonutSkillDraft.hasWritebackTag(skill.tags) {
                                    skillBadge("writeback", tint: .blue)
                                }
                                Text(skill.preferredSlot.rawValue)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("查看") {
                                    previewSkill = skill
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        DonutMarkdownSummaryCard(
                            text: skill.instructions,
                            placeholder: "暂无内置技能正文"
                        )
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var userSkillsSection: some View {
        Section("用户技能（按宿主隔离）") {
            DonutSettingsLabeledRow("技能目录", subtitle: "仅对 Focal 生效，避免跨应用串写") {
                HStack(spacing: 8) {
                    Text(store.storagePaths.userSkillsDirectory.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    #if canImport(AppKit)
                    Button("打开目录") { openSkillsDirectory() }
                        .buttonStyle(.borderless)
                    #endif
                }
            }

            HStack(spacing: 10) {
                Button {
                    showImporter = true
                } label: {
                    Label("导入 .md / 目录", systemImage: "square.and.arrow.down")
                }

                Button {
                    editingDraft = FocalDonutSkillDraft.newDraft()
                } label: {
                    Label("新建技能", systemImage: "plus")
                }

                Spacer()
            }

            if partition.user.isEmpty {
                Text("暂无用户自定义技能，支持新建或导入 .md / SKILL.md 目录。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(partition.user) { skill in
                    userSkillRow(skill)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let status = store.skillsStatusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func userSkillRow(_ skill: DonutSkill) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DonutSettingsLabeledRow(skill.name, subtitle: "\(skill.id) · \(skill.description)") {
                HStack(spacing: 8) {
                    if FocalDonutSkillDraft.hasWritebackTag(skill.tags) {
                        skillBadge("writeback", tint: .blue)
                    }
                    Text(skill.preferredSlot.rawValue)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("正文…") {
                        bodyEditingSkill = skill
                    }
                    .buttonStyle(.borderless)
                    Button("编辑") {
                        editingDraft = FocalDonutSkillDraft(from: skill)
                    }
                    .buttonStyle(.borderless)
                    Button("删除", role: .destructive) {
                        deleteSkill(id: skill.id)
                    }
                    .buttonStyle(.borderless)
                }
            }

            DonutMarkdownSummaryCard(
                text: skill.instructions,
                placeholder: "暂无技能指令正文"
            )
        }
        .padding(.vertical, 2)
    }

    private func skillBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func saveSkill(_ skill: DonutSkill) {
        do {
            try store.saveUserSkill(skill)
            errorMessage = nil
        } catch {
            errorMessage = "保存失败：\(error.localizedDescription)"
        }
    }

    private func deleteSkill(id: String) {
        do {
            try store.deleteUserSkill(id: id)
            errorMessage = nil
        } catch {
            errorMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                try store.importUserSkill(from: url)
                errorMessage = nil
            } catch {
                errorMessage = "导入失败：\(error.localizedDescription)"
            }
        case let .failure(error):
            errorMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func openSkillsDirectory() {
        #if canImport(AppKit)
        let dir = store.storagePaths.userSkillsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
        #endif
    }
}
