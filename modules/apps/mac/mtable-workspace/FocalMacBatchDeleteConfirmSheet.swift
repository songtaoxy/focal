#if os(macOS)
import FocalDesign
import SwiftUI

/// Five-stage single-task confirmation sheet for safe row deletion (`apple-native-design` spec).
struct FocalMacBatchDeleteConfirmSheet: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @State private var trashLinkedMarkdown: Bool = true
    @State private var promoteChildrenToRoot: Bool = true
    @State private var isDeleting: Bool = false

    private var impact: FocalBatchDeleteImpact? { controller.deleteImpactPreview }

    var body: some View {
        let count = impact?.rowCount ?? 0
        let childCount = impact?.promotedChildCount ?? 0
        let mdCount = impact?.linkedMarkdownCount ?? 0
        VStack(alignment: .leading, spacing: 14) {
            // Stage 1: Summary & impact stats
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 6) {
                    Text(count == 1 ? "确认删除此任务记录？" : "确认删除已选的 \(count) 条任务？")
                        .font(.headline)
                    HStack(spacing: 12) {
                        statChip(label: "记录", value: "\(count)", color: .red)
                        statChip(label: "将提升子任务", value: "\(childCount)", color: childCount > 0 ? .orange : .secondary)
                        statChip(label: "关联 .md", value: "\(mdCount)", color: mdCount > 0 ? .blue : .secondary)
                    }
                }
                Spacer()
            }

            Divider()

            // Stage 2: Markdown file handling policy
            VStack(alignment: .leading, spacing: 6) {
                Text("关联 Markdown 文件处理")
                    .font(FocalTypography.caption.weight(.semibold))
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Toggle(isOn: $trashLinkedMarkdown) {
                    Text("同时将关联 .md 移入系统废纸篓（可恢复）")
                        .font(.subheadline)
                }
                .toggleStyle(.checkbox)
                .disabled(mdCount == 0)
                Text(
                    mdCount == 0
                        ? "当前选中的均为轻量待办，无关联 .md 文件。"
                        : (trashLinkedMarkdown ? "将在删除表格记录后通过系统废纸篓移除 \(mdCount) 个关联 .md 文件。" : "仅删除表格记录，保留磁盘上全部 \(mdCount) 个 .md 原文件。")
                )
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }

            // Stage 3: Orphan-child protection preference
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $promoteChildrenToRoot) {
                    Text("将未选中的 \(childCount) 个子任务提升为顶层（清空 parent_id 防孤儿）")
                        .font(.subheadline)
                }
                .toggleStyle(.checkbox)
                .disabled(childCount == 0)
            }

            // Stage 4: Monospace read-only preview list
            VStack(alignment: .leading, spacing: 4) {
                Text("受影响清单预览")
                    .font(FocalTypography.caption.weight(.semibold))
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if let impact {
                            ForEach(impact.targets) { item in
                                let mdTag = item.sourceMDPath.map { path in
                                    trashLinkedMarkdown ? " [废纸篓: \(path)]" : " [保留: \(path)]"
                                } ?? " [轻量待办]"
                                Text("DEL  \(item.title)\(mdTag)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.primary)
                            }
                            if promoteChildrenToRoot && !impact.promotedChildren.isEmpty {
                                ForEach(impact.promotedChildren) { child in
                                    Text("TOP  \(child.title) (parent_id → 空)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(minHeight: 96, maxHeight: 170)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
            }

            // Stage 5: Right-aligned Cancel / Primary action
            HStack {
                Spacer()
                Button("取消") {
                    controller.isDeleteConfirmPresented = false
                    controller.deleteImpactPreview = nil
                }
                .keyboardShortcut(.cancelAction)

                Button(role: .destructive) {
                    isDeleting = true
                    Task {
                        _ = await controller.deleteSelectedRows(
                            promoteChildrenToRoot: promoteChildrenToRoot,
                            trashLinkedMarkdown: trashLinkedMarkdown
                        )
                        isDeleting = false
                    }
                } label: {
                    Text(isDeleting ? "正在删除…" : "确认删除 \(count) 条")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(count == 0 || isDeleting)
            }
        }
        .padding(18)
        .frame(width: 500)
    }

    private func statChip(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(.secondary)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.10)))
    }
}
#endif
