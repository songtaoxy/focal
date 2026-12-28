#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// macOS MVP split-view workspace powered by `AppCoordinator` and `FocalDesign` primitives.
struct MacWorkspaceView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject private var toolbarStore = FocalToolbarStore.shared
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.openSettings) var openSettings
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue
    @State var searchDraft: String = ""
    @State var isSearchExpanded: Bool = false
    @State var workbenchActions: FocalMacWorkbenchBarHost.Coordinator?
    @State var isDonutPresented: Bool = false
    @StateObject var mtableController = FocalMacMTableSessionController()
    @StateObject var baselineController = FocalMacBaselineController()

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
        .onAppear {
            if workbenchActions == nil {
                workbenchActions = FocalMacWorkbenchBarHost.Coordinator(controller: mtableController, showTabStrip: .constant(false))
            }
        }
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
                            onClearProject: {
                                Task {
                                    let allTasks = coordinator.viewPresets.first(where: { $0.id == ViewSpec.defaultAllTasks.id }) ?? .defaultAllTasks
                                    await coordinator.selectView(allTasks)
                                }
                            },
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
        coordinator.activeAnalyticsFilter != nil
            || coordinator.pendingCaptureDraft != nil
            || coordinator.errorBannerMessage != nil
    }

    var isShowingMTable: Bool {
        let baseTasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        let activeTasks = coordinator.filteredTasksBySelectedProject(baseTasks)
        return !isViewingClipProject && !coordinator.isClipVaultSelected && !coordinator.isAnalyticsSelected && !(activeTasks.isEmpty && mtableController.rowCount == 0)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        let mainItems = toolbarStore.visibleOrderedItems.filter { $0 != .more && $0 != .inspector }
        let searchQuery = mtableController.activeWorkbenchState(for: mtableController.activeTableID).searchQuery
        let showTransientSearch = isShowingMTable
            && !mainItems.contains(.search)
            && (isSearchExpanded || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        if FocalMacBatchActionBarLayout.shouldDisplay(isShowingMTable: isShowingMTable, controller: mtableController) {
            ToolbarItem(placement: .principal) { FocalMacBatchActionBar(controller: mtableController) }
        }
        ToolbarItem(placement: .automatic) {
            HStack(spacing: 6) { ForEach(mainItems) { toolbarItemView($0).id($0) } }
        }
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 4) {
                if showTransientSearch {
                    FocalMacToolbarSearchControl(controller: mtableController, isExpanded: $isSearchExpanded)
                }
                FocalMacToolbarMorePopoverButton(
                    store: toolbarStore,
                    coordinator: coordinator,
                    mtableController: mtableController,
                    baselineController: baselineController,
                    isShowingMTable: isShowingMTable,
                    onRunAction: { runToolbarMoreAction($0) },
                    onExpandSearch: { isSearchExpanded = true },
                    onShowStatusMenu: { activeWorkbenchCoordinator().showStatusMenu(anchor: nil) },
                    onPromptAddColumn: { activeWorkbenchCoordinator().promptAddColumn() },
                    onPromptDeleteColumn: { activeWorkbenchCoordinator().promptDeleteColumn(tableID: mtableController.activeTableID) },
                    onOpenViewsManager: { activeWorkbenchCoordinator().openViewsManagerSheet() },
                    onOpenSettings: { openSettings() }
                )
                if toolbarStore.isVisible(.inspector) {
                    inspectorToggleToolbarButton
                }
            }
        }
    }

    @ViewBuilder
    private var headerBanners: some View {
        if let filter = coordinator.activeAnalyticsFilter {
            SurfaceCard(tier: .tier2, padding: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .foregroundStyle(FocalColorPalette.accent.color)
                        Text("统计联动：\(filter.displayLabel)")
                            .font(FocalTypography.caption.weight(.semibold))
                            .foregroundStyle(FocalColorPalette.primaryText.color)
                        if let refMeta = analyticsFilterMetaText(filter) {
                            Text(refMeta)
                                .font(FocalTypography.numericMicro)
                                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.11))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(FocalColorPalette.accent.color.opacity(0.28), lineWidth: 1)
                    )

                    Spacer()

                    Button {
                        coordinator.clearAnalyticsDrilldown()
                    } label: {
                        Label("清除筛选", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        Task { await coordinator.returnToAnalytics() }
                    } label: {
                        Label("返回统计概览", systemImage: "chart.bar.xaxis")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }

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

    var isViewingClipProject: Bool {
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
        if let projectTitle = coordinator.selectedProjectTitle { return projectTitle }
        if let filter = coordinator.activeAnalyticsFilter { return "统计联动 · \(filter.displayLabel)" }
        return coordinator.selectedViewSpec?.displayTitle ?? "全部任务"
    }

    private func analyticsFilterMetaText(_ filter: AnalyticsDrilldownFilter) -> String? {
        guard let refDate = filter.referenceDate else { return nil }
        if case .completedOn = filter.kind { return nil }
        return "基准 \(refDate)"
    }
}
#endif
