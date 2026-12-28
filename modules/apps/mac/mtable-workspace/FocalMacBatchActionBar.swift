#if os(macOS)
import FocalDesign
import SwiftUI

/// Top-centered floating batch action capsule overlaid atop the table canvas below the header
/// so selecting or deselecting rows never shifts table headers (`0px` layout displacement).
struct FocalMacBatchActionBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    var topPadding: CGFloat = 38
    @State private var isFieldPopoverPresented = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let count = controller.selectedRowIDs.count
        Group {
            if count > 0 {
                capsuleBar(count: count)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: count > 0)
        .allowsHitTesting(count > 0)
    }

    private func capsuleBar(count: Int) -> some View {
        HStack(spacing: 8) {
            countBadge(count)
            Divider().frame(height: 16)
            statusButtons
            fieldEditButton
            Divider().frame(height: 16)
            deleteButton
            clearSelectionButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background { capsuleBackground }
        .padding(.top, topPadding)
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var statusButtons: some View {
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
    }

    private var fieldEditButton: some View {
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
    }

    private var deleteButton: some View {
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
    }

    private var clearSelectionButton: some View {
        Button {
            controller.clearSelection()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .foregroundStyle(FocalColorPalette.secondaryText.color)
        .accessibilityLabel("取消选择")
        .help("清空当前选区（Esc）")
    }

    private var capsuleBackground: some View {
        let shadowOpacity: Double = colorScheme == .dark ? 0.42 : 0.14
        return Capsule(style: .continuous)
            .fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme).opacity(0.95))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(FocalColorPalette.subtleBorderColor(for: colorScheme), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(shadowOpacity), radius: 14, y: 6)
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
