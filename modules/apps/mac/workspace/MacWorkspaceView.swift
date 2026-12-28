#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// macOS MVP split-view workspace powered by `AppCoordinator` and `FocalDesign` primitives.
struct MacWorkspaceView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var toolbarStore = FocalToolbarStore.shared
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.openSettings) private var openSettings
    @State var searchDraft: String = ""
    @State private var isDonutPresented: Bool = false
    @StateObject var mtableController = FocalMacMTableSessionController()
    @StateObject private var baselineController = FocalMacBaselineController()

    var body: some View {
        Group {
            if coordinator.activeSpace == nil {
                MacEmptyRepoView(coordinator: coordinator)
            } else {
                NavigationSplitView {
                    sidebarContent
                        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
                } detail: {
                    detailContent
                }
                .frame(minWidth: 780, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
            }
        }
        .onChange(of: coordinator.activeSearchQuery) { _, newValue in if searchDraft != newValue { searchDraft = newValue } }
        .task(id: coordinator.activeSpace?.repoPath) {
            await mtableController.attach(vaultRootPath: coordinator.activeSpace?.repoPath)
            syncMTableSidebarContext()
        }
        .onChange(of: sidebarContextSyncKey) { _, _ in syncMTableSidebarContext() }
    }

    private var detailContent: some View {
        let baseTasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        let activeTasks = coordinator.filteredTasksBySelectedProject(baseTasks)
        return VStack(alignment: .leading, spacing: 0) {
            if hasHeaderBanners {
                VStack(alignment: .leading, spacing: 8) {
                    headerBanners
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                Divider()
            }

            if isViewingClipProject || coordinator.isClipVaultSelected {
                ClipVaultView(coordinator: coordinator)
            } else if coordinator.isAnalyticsSelected {
                WorkspaceAnalyticsView(coordinator: coordinator)
            } else if activeTasks.isEmpty && mtableController.rowCount == 0 {
                MacEmptyTasksCard(coordinator: coordinator)
            } else {
                HStack(spacing: 0) {
                    FocalMacMTableWorkspacePane(
                        controller: mtableController,
                        baselineController: baselineController,
                        emptyStateActions: FocalMacEmptyStateActions(
                            alternatePresets: coordinator.viewPresets.filter { $0.id != coordinator.selectedViewSpec?.id },
                            onClearSearch: { coordinator.clearSearch() },
                            onClearProject: { coordinator.selectProject(path: nil) },
                            onSelectPreset: { spec in Task { await coordinator.selectView(spec) } }
                        )
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if mtableController.isInspectorPresented, let selectedRowID = mtableController.selectedRowID {
                        Divider()
                        FocalMacRecordInspectorView(
                            controller: mtableController,
                            rowID: selectedRowID,
                            onClose: {
                                mtableController.isInspectorPresented = false
                                coordinator.dismissTaskEditor()
                            }
                        )
                    }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .navigationTitle(activeTitle)
        .toolbar { toolbarContent }
        .sheet(isPresented: $coordinator.isCreateTaskPresented) { NewTaskSheetView(coordinator: coordinator) }
        .sheet(isPresented: $coordinator.isCreateProjectPresented) { NewProjectSheetView(coordinator: coordinator) }
        .macInboxTriageSupport(coordinator: coordinator)
        .macDonutAssistantSupport(coordinator: coordinator, isPresented: $isDonutPresented)
    }

    private var hasHeaderBanners: Bool {
        coordinator.pendingCaptureDraft != nil || coordinator.errorBannerMessage != nil
    }

    private var isShowingMTable: Bool {
        let baseTasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        let activeTasks = coordinator.filteredTasksBySelectedProject(baseTasks)
        return !isViewingClipProject && !coordinator.isClipVaultSelected && !coordinator.isAnalyticsSelected && !(activeTasks.isEmpty && mtableController.rowCount == 0)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        let visibleItems = toolbarStore.visibleOrderedItems
        let anchorInspectorRightmost = visibleItems.last == .inspector
        let mainItems = anchorInspectorRightmost ? Array(visibleItems.dropLast()) : visibleItems

        ToolbarItem(placement: .automatic) {
            HStack(spacing: 6) { ForEach(mainItems) { toolbarItemView($0).id($0) } }
        }
        if anchorInspectorRightmost {
            ToolbarItem(placement: .primaryAction) { inspectorToggleToolbarButton }
        }
    }

    @ViewBuilder
    private func toolbarItemView(_ item: FocalToolbarItemID) -> some View {
        switch item {
        case .modeSwitcher:
            if isShowingMTable { FocalMacModeSwitcherCapsule(controller: mtableController) }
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
                    else { Label("同步 .md", systemImage: "arrow.triangle.2.circlepath") }
                }
                .buttonStyle(.borderless).disabled(mtableController.isSyncing)
                .help(mtableController.isSyncing ? "正在同步工作区 .md 文件…" : "重新双向同步工作区 .md 文件与 focal.mtable")
            }
        case .undo:
            Button { Task { await coordinator.undo() } } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.borderless).disabled(!coordinator.canUndo)
                .help(coordinator.undoState.latestUndoLabel ?? "撤销上一字节级编辑")
        case .redo:
            Button { Task { await coordinator.redo() } } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                .buttonStyle(.borderless).disabled(!coordinator.canRedo)
                .help(coordinator.undoState.latestRedoLabel ?? "重做字节级编辑")
        case .reindex:
            Button { Task { await coordinator.reindexAll() } } label: { Label("刷新索引", systemImage: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(coordinator.isLoading)
                .help(coordinator.isLoading ? "正在刷新索引…" : "重新扫描工作区文件索引")
        case .workspaceStatus:
            workspaceStatusToolbarButton
        case .settings:
            Button { openSettings() } label: { Label("设置", systemImage: "gearshape") }
                .buttonStyle(.borderless).help("打开 Focal 设置 (⌘,)")
        case .inspector:
            inspectorToggleToolbarButton
        }
    }

    @ViewBuilder
    private var workspaceStatusToolbarButton: some View {
        if !coordinator.viewLoadIssues.isEmpty {
            MacViewIssuesBanner(coordinator: coordinator)
        } else {
            Button {
                Task { await coordinator.reloadWorkspaceConfiguration() }
            } label: {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .buttonStyle(.borderless)
            .disabled(coordinator.isLoading)
            .accessibilityLabel("工作区视图正常")
            .help("工作区视图配置正常，点击重新加载")
        }
    }

    private var canToggleInspector: Bool {
        !isViewingClipProject && !coordinator.isClipVaultSelected && !coordinator.isAnalyticsSelected && mtableController.rowCount > 0
    }

    private var inspectorToggleToolbarButton: some View {
        let isOpen = mtableController.isInspectorPresented && mtableController.selectedRowID != nil
        return Button {
            mtableController.toggleInspector()
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 16, weight: .regular))
                .frame(width: 30, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isOpen ? FocalColorPalette.accent.color.opacity(0.18) : Color.clear)
                )
                .foregroundStyle(isOpen ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canToggleInspector)
        .accessibilityLabel(isOpen ? "关闭记录详情" : "打开记录详情")
        .help(canToggleInspector ? (isOpen ? "关闭记录详情" : "打开记录详情") : "当前视图无可展开的任务记录")
    }

    @ViewBuilder
    private var headerBanners: some View {
        if let draft = coordinator.pendingCaptureDraft {
            SurfaceCard(tier: .tier2, padding: 10) {
                HStack {
                    Image(systemName: "link").foregroundStyle(FocalColorPalette.accent.color)
                    Text(draft.isEmpty ? "收到深链捕获请求（可按 ⌘⇧Space 唤起 QuickHUD 继续编辑）" : "深链捕获草稿：\(draft)")
                        .font(FocalTypography.caption)
                    Spacer()
                    Button("忽略") { _ = coordinator.consumePendingCaptureDraft() }.buttonStyle(.plain).font(FocalTypography.caption)
                }
            }
        }

        if let error = coordinator.errorBannerMessage {
            SurfaceCard(tier: .tier2, padding: 10) {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(FocalColorPalette.statusBlocked.color)
                    Text(error).font(FocalTypography.caption).lineLimit(2)
                    Spacer()
                    Button("关闭") { coordinator.dismissError() }.buttonStyle(.plain).font(FocalTypography.caption)
                }
            }
        }
    }

    private var isViewingClipProject: Bool {
        guard let selected = coordinator.selectedProjectPath else { return false }
        let normalizedSelected = ProjectNodeCodec.normalizeProjectPath(selected)
        let normalizedClip = ProjectNodeCodec.normalizeProjectPath(
            coordinator.activeVault?.clipSubdirectory ?? VaultDescriptor.defaultClipSubdirectory
        )
        return !normalizedClip.isEmpty && normalizedSelected == normalizedClip
    }

    private var activeTitle: String {
        if isViewingClipProject || coordinator.isClipVaultSelected { return "摘录" }
        if coordinator.isAnalyticsSelected { return "统计概览" }
        if let results = coordinator.searchResults {
            let base = "搜索“\(coordinator.activeSearchQuery)” (\(results.count))"
            return coordinator.selectedProjectTitle.map { "\(base) · \($0)" } ?? base
        }
        let base = coordinator.selectedViewSpec?.displayTitle ?? "Focal"
        return coordinator.selectedProjectTitle.map { "\(base) · \($0)" } ?? base
    }
}
#endif
