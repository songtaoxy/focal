#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// macOS MVP split-view workspace powered by `AppCoordinator` and `FocalDesign` primitives.
struct MacWorkspaceView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var searchDraft: String = ""
    @State private var isDonutPresented: Bool = false
    @StateObject private var mtableController = FocalMacMTableSessionController()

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
        .task(id: coordinator.activeSpace?.repoPath) { await mtableController.attach(vaultRootPath: coordinator.activeSpace?.repoPath) }
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let space = coordinator.activeSpace {
                MacSidebarVaultMenu(coordinator: coordinator, fallbackName: space.name)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                TextField("搜索任务 (FTS)…", text: $searchDraft)
                    .textFieldStyle(.plain)
                    .font(FocalTypography.body)
                    .onSubmit {
                        Task { await coordinator.searchFTS(query: searchDraft) }
                    }
                if !searchDraft.isEmpty {
                    Button { searchDraft = ""; coordinator.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
            )
            .padding(.horizontal, 12)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    sidebarSection("概览") {
                        AnalyticsSidebarRow(coordinator: coordinator)
                    }
                    sidebarSection("视图预设") {
                        ForEach(coordinator.viewPresets, id: \.id) { spec in
                            presetRow(for: spec)
                        }
                    }
                    MacProjectSidebarSection(
                        coordinator: coordinator,
                        nodes: coordinator.cachedProjectHierarchy
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .layoutPriority(1)
            .clipped()

            Divider()

            HStack {
                Toggle(isOn: includePrivateBinding) {
                    Label("含 #private", systemImage: coordinator.includePrivate ? "lock.open" : "lock.fill")
                        .font(FocalTypography.caption)
                }
                .toggleStyle(.switch).controlSize(.small)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.bottom, 10)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func sidebarSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(FocalTypography.caption).fontWeight(.semibold)
                .foregroundStyle(FocalColorPalette.tertiaryText.color).padding(.horizontal, 8).padding(.bottom, 2)
            content()
        }
    }

    private func presetRow(for spec: ViewSpec) -> some View {
        let isSelected = !coordinator.isAnalyticsSelected && !coordinator.isClipVaultSelected && coordinator.selectedViewSpec?.id == spec.id
        return Button { Task { await coordinator.selectView(spec) } } label: {
                HStack {
                    Text(spec.title)
                        .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                    Spacer()
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                    isSelected ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10) : Color.clear
                ))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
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
                    FocalMacMTableWorkspacePane(controller: mtableController).frame(maxWidth: .infinity, maxHeight: .infinity)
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
        coordinator.pendingCaptureDraft != nil || coordinator.errorBannerMessage != nil || !coordinator.viewLoadIssues.isEmpty
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button { coordinator.presentCreateTask() } label: { Label("新建任务", systemImage: "plus") }
                .keyboardShortcut("n", modifiers: .command)
                .help("新建单任务 .md 文件到 inbox/ 或指定项目目录 (⌘N)")
            Button { Task { await coordinator.undo() } } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                .disabled(!coordinator.canUndo)
                .help(coordinator.undoState.latestUndoLabel ?? "撤销上一字节级编辑")
            Button { Task { await coordinator.redo() } } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                .disabled(!coordinator.canRedo)
                .help(coordinator.undoState.latestRedoLabel ?? "重做字节级编辑")
            Button { Task { await coordinator.reindexAll() } } label: { Label("刷新索引", systemImage: "arrow.clockwise") }
                .disabled(coordinator.isLoading)
        }
        ToolbarItem(placement: .primaryAction) {
            inspectorToggleToolbarButton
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

        if !coordinator.viewLoadIssues.isEmpty {
            MacViewIssuesBanner(coordinator: coordinator)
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
        let base = coordinator.selectedViewSpec?.title ?? "Focal"
        return coordinator.selectedProjectTitle.map { "\(base) · \($0)" } ?? base
    }

    private var includePrivateBinding: Binding<Bool> {
        Binding(
            get: { coordinator.includePrivate },
            set: { newValue in Task { await coordinator.setIncludePrivate(newValue) } }
        )
    }
}
#endif
