#if os(macOS)
import FocalDesign
import SwiftUI

/// Composite desktop MTable workspace pane combining mode switcher capsule,
/// virtualized `MTableSurfaceView` host, and weighted progress rollup footer.
struct FocalMacMTableWorkspacePane: View {
    @ObservedObject var controller: FocalMacMTableSessionController

    var body: some View {
        VStack(spacing: 0) {
            FocalMacModeSwitcherBar(controller: controller)
            Divider()
            if let error = controller.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(FocalColorPalette.statusBlocked.color)
                    Text(error).font(FocalTypography.caption).lineLimit(1)
                    Spacer()
                    Button("关闭") { controller.dismissError() }
                        .buttonStyle(.plain)
                        .font(FocalTypography.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(FocalColorPalette.statusBlocked.color.opacity(0.10))
                Divider()
            }
            FocalMacTableHostView(controller: controller)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            FocalMacRollupFooterBar(controller: controller)
        }
    }
}

/// Top mode capsule bar toggling `lightList` / `projectEng`, quick todo creation, and `.md` resync.
struct FocalMacModeSwitcherBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme
    @State private var isQuickAddOpen = false
    @State private var quickTodoTitle = ""

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) {
                ForEach(FocalMacComplexityMode.allCases) { item in
                    modeCapsule(item)
                }
            }
            .padding(3)
            .background(
                Capsule(style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
            )

            if controller.isSyncing {
                ProgressView().controlSize(.small)
                Text("同步中…").font(FocalTypography.caption).foregroundStyle(FocalColorPalette.secondaryText.color)
            } else if let note = controller.lastSyncNote {
                Text(note).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color).lineLimit(1)
            }

            Spacer()

            Button {
                isQuickAddOpen = true
            } label: {
                Label("轻量待办", systemImage: "plus.circle")
                    .font(FocalTypography.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .popover(isPresented: $isQuickAddOpen, arrowEdge: .bottom) {
                quickAddPopover
            }

            Button {
                Task { await controller.resyncMarkdown() }
            } label: {
                Label("同步 .md", systemImage: "arrow.triangle.2.circlepath")
                    .font(FocalTypography.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(controller.isSyncing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func modeCapsule(_ item: FocalMacComplexityMode) -> some View {
        let isActive = (controller.mode == item)
        return Button {
            controller.switchMode(item)
        } label: {
            Label(item.title, systemImage: item.iconName)
                .font(isActive ? FocalTypography.caption.weight(.semibold) : FocalTypography.caption)
                .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private var quickAddPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("新建轻量待办（仅写 focal.mtable）")
                .font(FocalTypography.caption.weight(.semibold))
            TextField("输入标题…", text: $quickTodoTitle)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit(submitQuickTodo)
            HStack {
                Spacer()
                Button("取消") { isQuickAddOpen = false }
                    .keyboardShortcut(.cancelAction)
                Button("添加", action: submitQuickTodo)
                    .buttonStyle(.borderedProminent)
                    .disabled(quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
    }

    private func submitQuickTodo() {
        let title = quickTodoTitle
        quickTodoTitle = ""
        isQuickAddOpen = false
        Task { await controller.insertQuickTodo(title: title) }
    }
}

/// Bottom summary bar displaying weighted progress rollup and task counts.
struct FocalMacRollupFooterBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let s = controller.summary
        let ratio = max(0, min(1, s.weightedProgress / 100.0))
        return HStack(spacing: 12) {
            metricBadge(label: "总计", value: "\(s.totalCount)", color: FocalColorPalette.secondaryText.color)
            metricBadge(label: "完成", value: "\(s.doneCount)", color: FocalColorPalette.accent.color)
            metricBadge(label: "进行中", value: "\(s.inProgressCount)", color: .blue)
            if s.blockedCount > 0 {
                metricBadge(label: "阻塞", value: "\(s.blockedCount)", color: FocalColorPalette.statusBlocked.color)
            }
            if s.collapsedCount > 0 {
                metricBadge(label: "已折叠", value: "\(s.collapsedCount)", color: FocalColorPalette.tertiaryText.color)
            }
            Spacer()
            HStack(spacing: 8) {
                Text("加权进度")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme))
                        Capsule(style: .continuous)
                            .fill(FocalColorPalette.accent.color)
                            .frame(width: max(0, geo.size.width * ratio))
                    }
                }
                .frame(width: 110, height: 6)
                Text(String(format: "%.0f%%", s.weightedProgress))
                    .font(FocalTypography.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            Text("\(controller.mode.visibleColumnIDs.count) 列")
                .font(FocalTypography.caption.monospacedDigit())
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func metricBadge(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
        }
    }
}
#endif
