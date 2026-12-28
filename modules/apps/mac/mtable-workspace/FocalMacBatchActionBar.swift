#if os(macOS)
import FocalDesign
import SwiftUI

/// Shared layout and visibility rules for the toolbar-hosted batch action capsule.
enum FocalMacBatchActionBarLayout {
    static let toolbarHeight: CGFloat = 28
    static let horizontalPadding: CGFloat = 8
    static let verticalPadding: CGFloat = 2
    static let itemSpacing: CGFloat = 6

    static func shouldDisplay(isShowingMTable: Bool, sheetKind: FocalSheetKind, selectedCount: Int) -> Bool {
        isShowingMTable && sheetKind == .tasks && selectedCount > 0
    }

    @MainActor
    static func shouldDisplay(isShowingMTable: Bool, controller: FocalMacMTableSessionController) -> Bool {
        let kind = controller.activeSheetDescriptor?.kind ?? FocalSheetKind.resolve(tableID: controller.activeTableID)
        return shouldDisplay(isShowingMTable: isShowingMTable, sheetKind: kind, selectedCount: controller.selectedRowIDs.count)
    }
}

/// Compact batch action capsule hosted in the window toolbar `.principal` slot
/// so selecting rows never covers table headers or data rows (`0px` displacement).
struct FocalMacBatchActionBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    var isShowingMTable: Bool = true
    @State private var isFieldPopoverPresented = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let count = controller.selectedRowIDs.count
        let visible = FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: isShowingMTable, controller: controller)
        Group {
            if visible {
                capsuleBar(count: count)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: visible)
        .allowsHitTesting(visible)
    }

    private func capsuleBar(count: Int) -> some View {
        HStack(spacing: FocalMacBatchActionBarLayout.itemSpacing) {
            countBadge(count)
            Divider().frame(height: 14)
            statusButtons
            fieldEditButton
            Divider().frame(height: 14)
            deleteButton
            clearSelectionButton
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, FocalMacBatchActionBarLayout.horizontalPadding)
        .padding(.vertical, FocalMacBatchActionBarLayout.verticalPadding)
        .frame(height: FocalMacBatchActionBarLayout.toolbarHeight)
        .background { capsuleBackground }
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
        let shadowOpacity: Double = colorScheme == .dark ? 0.24 : 0.06
        return Capsule(style: .continuous)
            .fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme).opacity(0.92))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(FocalColorPalette.subtleBorderColor(for: colorScheme), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(shadowOpacity), radius: 2, y: 1)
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
