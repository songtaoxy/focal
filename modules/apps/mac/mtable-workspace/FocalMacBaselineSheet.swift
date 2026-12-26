#if os(macOS)
import FocalDesign
import FocalVaultBridge
import MTableKernel
import SwiftUI

/// Explicit single-task confirmation sheet for creating a milestone baseline snapshot.
/// Follows the 5-segment native sheet structure: summary, inputs, policy options,
/// monospace Git Tag preview, and Cancel / Create actions.
struct FocalMacCreateBaselineSheet: View {
    @ObservedObject var baselineController: FocalMacBaselineController
    let onPostCompact: @MainActor () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var slug = ""
    @State private var note = ""
    @State private var isPinned = true

    private var previewSuggestion: FocalBaselineGitTagSuggestion {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? "里程碑基线" : trimmedTitle
        let previewSlug = rawSlug.isEmpty ? (trimmedTitle.isEmpty ? "milestone" : trimmedTitle) : rawSlug
        return FocalBaselineGitTagSuggestion.forRecord(BaselineRecord(id: "preview", slug: previewSlug, title: effectiveTitle, createdAtMs: 0, creatorNode: "MAC1", tables: []))
    }

    private var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Summary header
            HStack(spacing: 10) {
                Image(systemName: "flag.checkered.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(FocalColorPalette.accent.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text("新建里程碑基线")
                        .font(.system(size: 15, weight: .semibold))
                    Text("冻结当前 focal.mtable 多表内容寻址快照（不修改正文 .md 文件）")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
            }

            // 2. Input fields
            Form {
                TextField("基线名称", text: $title, prompt: Text("例如：Q1 冻结 / M2 联调版"))
                TextField("可选标识 (slug)", text: $slug, prompt: Text("自动由名称规范化"))
                TextField("备注", text: $note, prompt: Text("记录范围、里程碑或变更背景"))
            }
            .formStyle(.grouped)
            .frame(height: 128)

            // 3. Policy options
            Toggle("创建后锁定基线（防误删）", isOn: $isPinned)
                .font(FocalTypography.caption)

            // 4. Read-only monospace Git Tag command preview
            gitTagPreviewBox(command: previewSuggestion.command)

            // 5. Right-aligned actions
            HStack {
                Spacer()
                Button("取消") {
                    baselineController.dismissCreateSheet()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(baselineController.isBusy ? "创建中…" : "创建基线") {
                    Task {
                        let created = await baselineController.createBaseline(
                            title: title,
                            slug: slug,
                            note: note,
                            isPinned: isPinned,
                            onPostCompact: onPostCompact
                        )
                        if created != nil { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid || baselineController.isBusy)
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    private func gitTagPreviewBox(command: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("推荐 Git Tag 命令（只读预览，不自动执行 git）")
                    .font(FocalTypography.caption.weight(.medium))
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Button {
                    baselineController.copyGitTagCommand(command)
                } label: {
                    Label("复制命令", systemImage: "doc.on.doc")
                        .font(FocalTypography.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Text(command)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.10)))
        }
    }
}

/// Explicit single-task confirmation sheet for non-destructive rollback with `autoPreRestore`.
struct FocalMacRestoreBaselineSheet: View {
    @ObservedObject var baselineController: FocalMacBaselineController
    let target: BaselineRecord
    let syncCoordinator: VaultSyncCoordinator?
    let onPostCompact: @MainActor () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var alignMarkdownYAML = true
    @State private var completedResult: FocalBaselineRestoreResult?

    private var summary: TableBaselineDiffSummary {
        baselineController.workbenchState.activeBaselineID == target.id
            ? baselineController.workbenchState.summary
            : .zero
    }

    private var gitTagCommand: String {
        FocalBaselineGitTagSuggestion.forRecord(target).command
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1. Summary header
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(completedResult == nil ? "安全回滚至基线" : "已完成安全回滚")
                        .font(.system(size: 15, weight: .semibold))
                    Text("目标：\(target.title)（自动创建 autoPreRestore 备份）")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
            }

            // 2. Stats & target summary
            HStack(spacing: 8) {
                statPill(label: "新增", value: "+\(summary.addedRowCount)", tint: Color(red: 0.06, green: 0.62, blue: 0.36))
                statPill(label: "移除", value: "-\(summary.removedRowCount)", tint: .secondary)
                statPill(label: "变更项", value: "\(summary.modifiedCellCount)", tint: .orange)
                if summary.delayedDateCellCount > 0 {
                    statPill(label: "延期项", value: "\(summary.delayedDateCellCount)", tint: FocalColorPalette.statusBlocked.color)
                }
                Spacer()
            }

            // 3. Policy options
            VStack(alignment: .leading, spacing: 6) {
                Label("回滚前自动保存当前状态为 autoPreRestore 快照，可随时撤销。", systemImage: "shield.checkmark.fill")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Toggle("同步对齐受影响 .md 文件 YAML 头（严禁删除正文）", isOn: $alignMarkdownYAML)
                    .font(FocalTypography.caption)
                    .disabled(completedResult != nil)
            }

            // 4. Read-only monospace preview (preserved unlinked paths + Git Tag command)
            VStack(alignment: .leading, spacing: 8) {
                if let res = completedResult {
                    let backupTitle = res.autoPreRestoreBaseline?.title ?? "autoPreRestore"
                    Text("已创建恢复前备份：\(backupTitle) · 影响 \(res.affectedRowCount) 行 · 对齐 \(res.alignedMarkdownResults.count) 个 YAML")
                        .font(FocalTypography.caption.weight(.medium))
                        .foregroundStyle(FocalColorPalette.accent.color)
                    if !res.preservedUnlinkedMarkdownPaths.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("以下未关联 .md 正文已原样保留（未删除）：")
                                .font(FocalTypography.caption)
                                .foregroundStyle(.orange)
                            ScrollView {
                                Text(res.preservedUnlinkedMarkdownPaths.joined(separator: "\n"))
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 72)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.08)))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("推荐 Git Tag 命令（可一键复制）")
                            .font(FocalTypography.caption.weight(.medium))
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                        Spacer()
                        Button {
                            baselineController.copyGitTagCommand(gitTagCommand)
                        } label: {
                            Label("复制命令", systemImage: "doc.on.doc").font(FocalTypography.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Text(gitTagCommand)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.10)))
                }
            }

            // 5. Right-aligned actions
            HStack {
                Spacer()
                if completedResult == nil {
                    Button("取消") {
                        baselineController.dismissRestoreSheet()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button(baselineController.isBusy ? "回滚中…" : "确认安全回滚") {
                        Task {
                            let res = await baselineController.confirmRestore(
                                id: target.id,
                                syncCoordinator: syncCoordinator,
                                alignMarkdownYAML: alignMarkdownYAML,
                                onPostCompact: onPostCompact
                            )
                            if let res {
                                if res.preservedUnlinkedMarkdownPaths.isEmpty {
                                    baselineController.dismissRestoreSheet()
                                    dismiss()
                                } else {
                                    completedResult = res
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(baselineController.isBusy)
                } else {
                    Button("完成") {
                        baselineController.dismissRestoreSheet()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 480)
    }

    private func statPill(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule(style: .continuous).fill(tint.opacity(0.12)))
    }
}
#endif
