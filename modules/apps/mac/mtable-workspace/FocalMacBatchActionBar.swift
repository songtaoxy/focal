#if os(macOS)
import FocalDesign
import SwiftUI

/// Zero-footprint contextual batch action bar that stays completely hidden when no row is selected
/// and surfaces in-place actions whenever 1 or more rows are selected.
struct FocalMacBatchActionBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @State private var isFieldPopoverPresented = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let count = controller.selectedRowIDs.count
        if count > 0 {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    countBadge(count)
                    Divider().frame(height: 16)
                    Button {
                        Task { await controller.batchSetStatus(to: "done") }
                    } label: {
                        Label("完成", systemImage: "checkmark.circle")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("将已选任务全部标记为完成（进度设为 100%）")

                    Button {
                        Task { await controller.batchSetStatus(to: "todo") }
                    } label: {
                        Label("待办", systemImage: "circle")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("将已选任务全部设为待办")

                    Button {
                        isFieldPopoverPresented = true
                    } label: {
                        Label("批量改字段", systemImage: "slider.horizontal.3")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("批量修改状态、优先级、父任务、里程碑、分组、负责人、标签、排期或截止日期")
                    .popover(isPresented: $isFieldPopoverPresented, arrowEdge: .bottom) {
                        FocalMacBatchFieldEditPopover(
                            controller: controller,
                            isPresented: $isFieldPopoverPresented
                        )
                    }

                    Spacer(minLength: 8)

                    Button(role: .destructive) {
                        controller.requestDeleteSelectedRows()
                    } label: {
                        Label("删除…", systemImage: "trash")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(.red)
                    .help("打开安全删除确认窗口（⌫ / Delete）")

                    Button {
                        controller.clearSelection()
                    } label: {
                        Label("取消选择", systemImage: "xmark")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                    .help("清空当前选区（Esc）")
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
                Divider()
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("已选 \(count) 条")
            .font(FocalTypography.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(FocalColorPalette.accent.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13))
            )
    }
}
#endif
