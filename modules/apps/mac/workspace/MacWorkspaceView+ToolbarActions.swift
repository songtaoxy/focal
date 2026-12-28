#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import MTableMacWorkbench
import SwiftUI

/// Toolbar item builders and workbench menu/sheet bridges split from `MacWorkspaceView`.
extension MacWorkspaceView {
    @ViewBuilder
    func toolbarItemView(_ item: FocalToolbarItemID) -> some View {
        let state = mtableController.activeWorkbenchState(for: mtableController.activeTableID)
        let summaryCount = state.columnSummaries.values.filter { $0 != .none }.count
        switch item {
        case .search:
            if isShowingMTable { FocalMacToolbarSearchControl(controller: mtableController, isExpanded: $isSearchExpanded) }
        case .filter:
            if isShowingMTable {
                toolbarActionButton("筛选", icon: item.iconName, help: item.helpText, badge: state.filterRules.count, active: !state.filterRules.isEmpty) {
                    activeWorkbenchCoordinator().openFilterSheet()
                }
            }
        case .statusSort:
            if isShowingMTable {
                toolbarActionButton("排序状态", icon: item.iconName, help: item.helpText, badge: state.effectiveMultiSorts.count, active: !state.effectiveMultiSorts.isEmpty) {
                    activeWorkbenchCoordinator().showStatusMenu(anchor: nil)
                }
            }
        case .modeSwitcher:
            if isShowingMTable { FocalMacModeSwitcherCapsule(controller: mtableController) }
        case .views:
            if isShowingMTable { toolbarActionButton("视图", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().showViewsMenu(anchor: nil) } }
        case .group:
            if isShowingMTable {
                toolbarActionButton("分组", icon: item.iconName, help: item.helpText, active: state.groupByColumnID != nil) {
                    activeWorkbenchCoordinator().showGroupMenu(anchor: nil)
                }
            }
        case .tableStyle:
            if isShowingMTable { toolbarActionButton("风格", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().showStyleMenu(anchor: nil) } }
        case .columnWidth:
            if isShowingMTable { toolbarActionButton("列宽", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().showWidthMenu(anchor: nil) } }
        case .focusMode:
            if isShowingMTable {
                toolbarActionButton("专注", icon: item.iconName, help: item.helpText, active: state.isFocusMode) {
                    mtableController.mutateActiveWorkbenchState { $0.isFocusMode.toggle() }
                }
            }
        case .fields:
            if isShowingMTable { toolbarActionButton("字段", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().openFieldsSheet() } }
        case .stats:
            if isShowingMTable { toolbarActionButton("统计", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().openStatsSheet() } }
        case .summary:
            if isShowingMTable {
                toolbarActionButton("汇总", icon: item.iconName, help: item.helpText, badge: summaryCount, active: summaryCount > 0) {
                    activeWorkbenchCoordinator().showSummaryMenu(anchor: nil)
                }
            }
        case .export:
            if isShowingMTable { toolbarActionButton("导出", icon: item.iconName, help: item.helpText) { activeWorkbenchCoordinator().showExportMenu(anchor: nil) } }
        case .baseline:
            if isShowingMTable { FocalMacBaselineToolbarControl(controller: mtableController, baselineController: baselineController) }
        case .quickTodo:
            if isShowingMTable { FocalMacQuickTodoButton(controller: mtableController).buttonStyle(.borderless).controlSize(.small) }
        case .newTask:
            Button { coordinator.presentCreateTask() } label: { Label("新建任务", systemImage: "plus") }
                .buttonStyle(.borderless).keyboardShortcut("n", modifiers: .command)
                .help("新建单任务 .md 文件到 inbox/ 或指定项目目录 (⌘N)")
        case .syncMarkdown:
            if isShowingMTable {
                Button { Task { await mtableController.resyncMarkdown() } } label: {
                    if mtableController.isSyncing { ProgressView().controlSize(.mini).frame(width: 16, height: 16) }
                    else { Label("同步 .md", systemImage: item.iconName) }
                }
                .buttonStyle(.borderless).disabled(mtableController.isSyncing)
                .help(mtableController.isSyncing ? "正在同步工作区 .md 文件…" : item.helpText)
            }
        case .undo:
            Button { Task { await coordinator.undo() } } label: { Label("撤销", systemImage: item.iconName) }
                .buttonStyle(.borderless).disabled(!coordinator.canUndo)
                .help(coordinator.undoState.latestUndoLabel ?? "撤销上一字节级编辑")
        case .redo:
            Button { Task { await coordinator.redo() } } label: { Label("重做", systemImage: item.iconName) }
                .buttonStyle(.borderless).disabled(!coordinator.canRedo)
                .help(coordinator.undoState.latestRedoLabel ?? "重做字节级编辑")
        case .reindex:
            Button { Task { await coordinator.reindexAll() } } label: { Label("刷新索引", systemImage: item.iconName) }
                .buttonStyle(.borderless).disabled(coordinator.isLoading)
                .help(coordinator.isLoading ? "正在刷新索引…" : item.helpText)
        case .workspaceStatus:
            workspaceStatusToolbarButton
        case .settings:
            Button { openSettings() } label: { Label("设置", systemImage: item.iconName) }
                .buttonStyle(.borderless).help(item.helpText)
        case .more, .inspector:
            EmptyView()
        }
    }

    func runToolbarMoreAction(_ item: FocalToolbarItemID) {
        let wb = activeWorkbenchCoordinator()
        switch item {
        case .search: isSearchExpanded = true
        case .filter: wb.openFilterSheet()
        case .statusSort: wb.showStatusMenu(anchor: nil)
        case .modeSwitcher:
            mtableController.selectTasksView(
                mtableController.mode == .lightList ? FocalMacComplexityMode.projectEng.viewID : FocalMacComplexityMode.lightList.viewID
            )
        case .views: wb.showViewsMenu(anchor: nil)
        case .group: wb.showGroupMenu(anchor: nil)
        case .tableStyle: wb.showStyleMenu(anchor: nil)
        case .columnWidth: wb.showWidthMenu(anchor: nil)
        case .focusMode: mtableController.mutateActiveWorkbenchState { $0.isFocusMode.toggle() }
        case .fields: wb.openFieldsSheet()
        case .stats: wb.openStatsSheet()
        case .summary: wb.showSummaryMenu(anchor: nil)
        case .export: wb.showExportMenu(anchor: nil)
        case .baseline: baselineController.presentCreateSheet()
        case .quickTodo: promptQuickTodoFromToolbar()
        case .newTask: coordinator.presentCreateTask()
        case .syncMarkdown: Task { await mtableController.resyncMarkdown() }
        case .undo: Task { await coordinator.undo() }
        case .redo: Task { await coordinator.redo() }
        case .reindex: Task { await coordinator.reindexAll() }
        case .workspaceStatus: Task { await coordinator.reloadWorkspaceConfiguration() }
        case .settings: openSettings()
        case .more, .inspector: break
        }
    }

    private func promptQuickTodoFromToolbar() {
        let alert = NSAlert()
        alert.messageText = "新建轻量待办（仅写 focal.mtable）"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "输入标题…"
        alert.accessoryView = field
        alert.addButton(withTitle: "添加"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task { await mtableController.insertQuickTodo(title: title) }
    }

    func activeWorkbenchCoordinator() -> FocalMacWorkbenchBarHost.Coordinator {
        let wb = workbenchActions ?? FocalMacWorkbenchBarHost.Coordinator(controller: mtableController, showTabStrip: .constant(false))
        wb.controller = mtableController
        wb.syncThemePalette(colorScheme: colorScheme, themePreset: FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset)
        return wb
    }

    private func toolbarActionButton(_ title: String, icon: String, help: String, badge: Int = 0, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Label(title, systemImage: icon)
                if badge > 0 {
                    Text("\(badge)").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(FocalColorPalette.accent.color)
                }
            }
            .foregroundStyle(active ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
        }
        .buttonStyle(.borderless).help(help)
    }

    @ViewBuilder
    var workspaceStatusToolbarButton: some View {
        if !coordinator.viewLoadIssues.isEmpty {
            MacViewIssuesBanner(coordinator: coordinator)
        } else {
            Button { Task { await coordinator.reloadWorkspaceConfiguration() } } label: {
                Image(systemName: "checkmark.circle").font(.system(size: 13)).foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .buttonStyle(.borderless).disabled(coordinator.isLoading)
            .accessibilityLabel("工作区视图正常").help("工作区视图配置正常，点击重新加载")
        }
    }

    var canToggleInspector: Bool {
        !isViewingClipProject && !coordinator.isClipVaultSelected && !coordinator.isAnalyticsSelected && mtableController.rowCount > 0
    }

    var inspectorToggleToolbarButton: some View {
        let isOpen = mtableController.isInspectorPresented && mtableController.selectedRowID != nil
        return Button { mtableController.toggleInspector() } label: {
            Image(systemName: "sidebar.right").font(.system(size: 16, weight: .regular)).frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isOpen ? FocalColorPalette.accent.color.opacity(0.18) : Color.clear))
                .foregroundStyle(isOpen ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canToggleInspector)
        .accessibilityLabel(isOpen ? "关闭记录详情" : "打开记录详情")
        .help(canToggleInspector ? (isOpen ? "关闭记录详情" : "打开记录详情") : "当前视图无可展开的任务记录")
    }
}
#endif
