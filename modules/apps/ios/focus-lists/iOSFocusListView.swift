#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI
import UniformTypeIdentifiers

/// iOS MVP focus list shell supporting preset chips, five-state glyph taps, haptics,
/// and the floating Clipboard-to-iCloud-Markdown capsule overlay.
struct iOSFocusListView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var wakeDetector: PasteboardWakeDetector
    @ObservedObject var clipController: iOSClipCapsuleController
    @Environment(\.colorScheme) private var colorScheme

    private static let analyticsChipID = "__analytics__"

    @State private var selectedPresetID: String = ViewSpec.defaultTodayFocus.id
    @State private var isImportingRepo = false
    @State private var isDonutSettingsPresented = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !coordinator.viewPresets.isEmpty {
                        FilterChipGroup(
                            items: presetChipItems,
                            selection: $selectedPresetID
                        ) { newID in
                            if newID == Self.analyticsChipID {
                                Task { await coordinator.selectAnalytics() }
                            } else {
                                Task { await coordinator.selectView(id: newID) }
                            }
                        }
                    }

                    if let error = coordinator.errorBannerMessage {
                        SurfaceCard(tier: .tier2, padding: 10) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(FocalColorPalette.statusBlocked.color)
                                Text(error)
                                    .font(FocalTypography.caption)
                                    .lineLimit(2)
                                Spacer()
                                Button("关闭") { coordinator.dismissError() }
                                    .font(FocalTypography.caption)
                                    .buttonStyle(.plain)
                            }
                        }
                    }

                    if coordinator.activeSpace == nil {
                        emptyStateCard
                    } else if coordinator.isAnalyticsSelected {
                        iOSWorkspaceAnalyticsView(coordinator: coordinator)
                    } else {
                        iOSFocusTaskListSection(coordinator: coordinator)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .padding(.bottom, 76)
            }
            .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
            .navigationTitle(navigationTitleText)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        FocalHaptics.playSelectionTick()
                        Task { await coordinator.setIncludePrivate(!coordinator.includePrivate) }
                    } label: {
                        Image(systemName: coordinator.includePrivate ? "lock.open" : "lock.fill")
                    }
                    .accessibilityLabel(coordinator.includePrivate ? "隐藏私密任务" : "显示私密任务")

                    if coordinator.activeSpace != nil {
                        Menu {
                            Button {
                                FocalHaptics.playSelectionTick()
                                isImportingRepo = true
                            } label: {
                                Label("切换仓库目录", systemImage: "folder")
                            }
                            Button {
                                FocalHaptics.playSelectionTick()
                                Task { await coordinator.refreshWorkspaceOnForeground() }
                            } label: {
                                Label("刷新仓库索引", systemImage: "arrow.clockwise")
                            }
                        } label: {
                            Image(systemName: "folder.badge.gearshape")
                        }
                        .accessibilityLabel("仓库管理")
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if coordinator.activeSpace != nil {
                        Button {
                            FocalHaptics.play(.softImpact)
                            coordinator.presentCreateTask()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .accessibilityLabel("新建任务")
                    }

                    Button {
                        FocalHaptics.play(.softImpact)
                        Task { await clipController.openComposerFromClipboard(wakeDetector: wakeDetector) }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .accessibilityLabel("摘录剪贴板为 iCloud Markdown")

                    Menu {
                        if coordinator.activeSpace != nil {
                            Button {
                                FocalHaptics.playSelectionTick()
                                selectedPresetID = Self.analyticsChipID
                                Task { await coordinator.selectAnalytics() }
                            } label: {
                                Label("统计概览", systemImage: "chart.bar.xaxis")
                            }
                        }
                        Button {
                            FocalHaptics.play(.softImpact)
                            Task { await coordinator.undo() }
                        } label: {
                            Label("撤销", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(!coordinator.canUndo)

                        Button {
                            FocalHaptics.play(.softImpact)
                            Task { await coordinator.redo() }
                        } label: {
                            Label("重做", systemImage: "arrow.uturn.forward")
                        }
                        .disabled(!coordinator.canRedo)
                        Button { FocalHaptics.playSelectionTick(); isDonutSettingsPresented = true } label: {
                            Label("AI 模型与隐私设置", systemImage: "sparkles")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多操作")
                }
            }
            .fileImporter(
                isPresented: $isImportingRepo,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let folderURL = urls.first else { return }
                openFolder(folderURL)
            }
            .sheet(isPresented: $coordinator.isCreateTaskPresented) {
                iOSNewTaskSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $isDonutSettingsPresented) {
                NavigationStack {
                    FocalDonutSettingsView(store: .shared)
                        .navigationTitle("AI 模型与隐私")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { isDonutSettingsPresented = false } } }
                }
            }
            .onChange(of: coordinator.selectedViewSpec?.id) { _, newID in
                if !coordinator.isAnalyticsSelected, let newID, selectedPresetID != newID {
                    selectedPresetID = newID
                }
            }
            .onChange(of: coordinator.isAnalyticsSelected) { _, isAnalytics in
                if isAnalytics {
                    selectedPresetID = Self.analyticsChipID
                } else if let id = coordinator.selectedViewSpec?.id {
                    selectedPresetID = id
                }
            }
            .onChange(of: coordinator.pendingCaptureDraft) { _, draft in
                guard let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if coordinator.activeSpace != nil && !coordinator.isCreateTaskPresented {
                    coordinator.presentCreateTask(inProject: "inbox")
                }
            }
            .onAppear {
                if coordinator.isAnalyticsSelected {
                    selectedPresetID = Self.analyticsChipID
                } else if let id = coordinator.selectedViewSpec?.id {
                    selectedPresetID = id
                }
            }
            .iosHybridVoiceOverlay(coordinator: coordinator)
            .iosClipCapsuleOverlay(
                coordinator: coordinator,
                wakeDetector: wakeDetector,
                clipController: clipController
            )
        }
    }

    private var emptyStateCard: some View {
        SurfaceCard(tier: .tier1, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("尚未打开仓库")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Text("请选择一个本地或 iCloud Drive 中的 Focal Markdown 仓库目录以同步 Focus Lists；剪贴板摘录（右上角图标或底部自动胶囊）可直接独立存入 iCloud。")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                HStack(spacing: 10) {
                    Button {
                        FocalHaptics.playSelectionTick()
                        isImportingRepo = true
                    } label: {
                        Label("选择仓库目录", systemImage: "folder")
                            .font(FocalTypography.bodyMedium)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        FocalHaptics.play(.softImpact)
                        Task { await clipController.openComposerFromClipboard(wakeDetector: wakeDetector) }
                    } label: {
                        Label("摘录剪贴板", systemImage: "doc.on.clipboard")
                            .font(FocalTypography.bodyMedium)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var navigationTitleText: String {
        if coordinator.isAnalyticsSelected { return "统计概览" }
        return coordinator.selectedViewSpec?.title ?? "Focal"
    }

    private var presetChipItems: [FilterChipItem<String>] {
        var items = coordinator.viewPresets.map { spec in
            FilterChipItem(id: spec.id, title: spec.title)
        }
        if coordinator.activeSpace != nil {
            items.append(FilterChipItem(id: Self.analyticsChipID, title: "统计概览"))
        }
        return items
    }

    private func openFolder(_ url: URL) {
        Task {
            await coordinator.openAndRememberFolder(url)
        }
    }
}
#endif
