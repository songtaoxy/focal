#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// macOS MVP split-view workspace powered by `AppCoordinator` and `FocalDesign` primitives.
struct MacWorkspaceView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var searchDraft: String = ""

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
            }
        }
        .onChange(of: coordinator.activeSearchQuery) { _, newValue in
            if searchDraft != newValue {
                searchDraft = newValue
            }
        }
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let space = coordinator.activeSpace {
                HStack(spacing: 8) {
                    Image(systemName: "tray.full.fill")
                        .foregroundStyle(FocalColorPalette.accent.color)
                    Text(space.name)
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        Task { await coordinator.closeActiveSpace() }
                    } label: {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                    .buttonStyle(.plain)
                    .help("关闭当前仓库")
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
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
                    Button {
                        searchDraft = ""
                        coordinator.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
            )
            .padding(.horizontal, 12)

            List {
                Section("视图预设") {
                    ForEach(coordinator.viewPresets, id: \.id) { spec in
                        presetRow(for: spec)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                Toggle(isOn: includePrivateBinding) {
                    Label("含 #private", systemImage: coordinator.includePrivate ? "lock.open" : "lock.fill")
                        .font(FocalTypography.caption)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func presetRow(for spec: ViewSpec) -> some View {
        let isSelected = coordinator.selectedViewSpec?.id == spec.id
        return Button {
            Task { await coordinator.selectView(spec) }
        } label: {
            HStack {
                Text(spec.title)
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(
                        isSelected
                            ? FocalColorPalette.accent.color
                            : FocalColorPalette.primaryText.color
                    )
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(
            isSelected
                ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
                : Color.clear
        )
    }

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBanners

                if let snapshot = coordinator.snapshot,
                   coordinator.searchResults == nil,
                   coordinator.selectedViewSpec?.showLeafRollup != false {
                    SurfaceCard(tier: .tier1, padding: 14) {
                        LeafRollupBar(
                            estimatedMinutes: snapshot.totalRollup.estimatedMinutesSum,
                            actualMinutes: snapshot.totalRollup.actualMinutesSum,
                            completedCount: snapshot.totalRollup.doneLeafCount,
                            totalCount: snapshot.totalRollup.leafCount,
                            label: "叶子工时汇总"
                        )
                    }
                }

                let buckets = MacTaskGroupBucket.build(
                    from: coordinator.searchResults ?? coordinator.snapshot?.tasks ?? [],
                    groupBy: coordinator.searchResults != nil ? .none : (coordinator.selectedViewSpec?.groupBy ?? .none)
                )
                if buckets.isEmpty {
                    SurfaceCard(tier: .tier1, padding: 20) {
                        Text(coordinator.searchResults != nil ? "未找到匹配的任务。" : "当前视图下暂无任务。")
                            .font(FocalTypography.body)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                    }
                } else {
                    ForEach(buckets) { bucket in
                        MacTaskGroupSection(
                            bucket: bucket,
                            highlightedAnchor: coordinator.highlightedTaskAnchor
                        ) { anchorID, nextStatus in
                            Task {
                                await coordinator.toggleTaskStatus(anchorID: anchorID, to: nextStatus)
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .navigationTitle(activeTitle)
        .toolbar { toolbarContent }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                Task { await coordinator.undo() }
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
            }
            .disabled(!coordinator.canUndo)
            .help(coordinator.undoState.latestUndoLabel ?? "撤销上一字节级编辑")

            Button {
                Task { await coordinator.redo() }
            } label: {
                Label("重做", systemImage: "arrow.uturn.forward")
            }
            .disabled(!coordinator.canRedo)
            .help(coordinator.undoState.latestRedoLabel ?? "重做字节级编辑")

            Button {
                Task { await coordinator.reindexAll() }
            } label: {
                Label("刷新索引", systemImage: "arrow.clockwise")
            }
            .disabled(coordinator.isLoading)
        }
    }

    @ViewBuilder
    private var headerBanners: some View {
        if let draft = coordinator.pendingCaptureDraft {
            SurfaceCard(tier: .tier2, padding: 10) {
                HStack {
                    Image(systemName: "link").foregroundStyle(FocalColorPalette.accent.color)
                    Text(draft.isEmpty ? "收到深链捕获请求 (QuickHUD 将在 Wave 3 接入)" : "深链捕获草稿：\(draft)")
                        .font(FocalTypography.caption)
                    Spacer()
                    Button("忽略") { _ = coordinator.consumePendingCaptureDraft() }
                        .buttonStyle(.plain)
                        .font(FocalTypography.caption)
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
                    Button("关闭") { coordinator.dismissError() }
                        .buttonStyle(.plain)
                        .font(FocalTypography.caption)
                }
            }
        }

        if !coordinator.viewLoadIssues.isEmpty {
            BorderlessPill(
                text: "视图配置隔离异常 \(coordinator.viewLoadIssues.count)",
                systemImage: "exclamationmark.circle",
                tint: FocalColorPalette.priorityP1.color,
                isMonospacedNumeric: true
            )
        }
    }

    private var activeTitle: String {
        if let results = coordinator.searchResults {
            return "搜索“\(coordinator.activeSearchQuery)” (\(results.count))"
        }
        return coordinator.selectedViewSpec?.title ?? "Focal"
    }

    private var includePrivateBinding: Binding<Bool> {
        Binding(
            get: { coordinator.includePrivate },
            set: { newValue in Task { await coordinator.setIncludePrivate(newValue) } }
        )
    }
}
#endif
