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

    @State private var selectedPresetID: String = ViewSpec.defaultTodayFocus.id
    @State private var isImportingRepo = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !coordinator.viewPresets.isEmpty {
                        FilterChipGroup(
                            items: presetChipItems,
                            selection: $selectedPresetID
                        ) { newID in
                            Task { await coordinator.selectView(id: newID) }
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
                    } else {
                        activeTaskContent
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .padding(.bottom, 76)
            }
            .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
            .navigationTitle(coordinator.selectedViewSpec?.title ?? "Focal")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        FocalHaptics.playSelectionTick()
                        Task { await coordinator.setIncludePrivate(!coordinator.includePrivate) }
                    } label: {
                        Image(systemName: coordinator.includePrivate ? "lock.open" : "lock.fill")
                    }
                    .accessibilityLabel(coordinator.includePrivate ? "隐藏私密任务" : "显示私密任务")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        FocalHaptics.play(.softImpact)
                        Task { await clipController.openComposerFromClipboard(wakeDetector: wakeDetector) }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .accessibilityLabel("摘录剪贴板为 iCloud Markdown")

                    Button {
                        FocalHaptics.play(.softImpact)
                        Task { await coordinator.undo() }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!coordinator.canUndo)

                    Button {
                        FocalHaptics.play(.softImpact)
                        Task { await coordinator.redo() }
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(!coordinator.canRedo)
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
            .onChange(of: coordinator.selectedViewSpec?.id) { _, newID in
                if let newID, selectedPresetID != newID {
                    selectedPresetID = newID
                }
            }
            .onAppear {
                if let id = coordinator.selectedViewSpec?.id {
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

    @ViewBuilder
    private var activeTaskContent: some View {
        if let snapshot = coordinator.snapshot,
           coordinator.selectedViewSpec?.showLeafRollup != false {
            SurfaceCard(tier: .tier1, padding: 14) {
                LeafRollupBar(
                    estimatedMinutes: snapshot.totalRollup.estimatedMinutesSum,
                    actualMinutes: snapshot.totalRollup.actualMinutesSum,
                    completedCount: snapshot.totalRollup.doneLeafCount,
                    totalCount: snapshot.totalRollup.leafCount,
                    label: "专注汇总"
                )
            }
        }

        let allTasks = coordinator.snapshot?.tasks ?? []
        iOSProjectTreeSection(
            coordinator: coordinator,
            nodes: coordinator.projectHierarchy(for: allTasks)
        )
        let tasks = coordinator.filteredTasksBySelectedProject(allTasks)
        if tasks.isEmpty {
            SurfaceCard(tier: .tier1, padding: 18) {
                Text("当前视图暂无任务。")
                    .font(FocalTypography.body)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }
        } else {
            SurfaceCard(tier: .tier1, padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(tasks) { task in
                        let isHighlighted = coordinator.highlightedTaskAnchor == task.anchorID
                        HStack(spacing: 10) {
                            TaskStatusGlyph(status: task.status, size: 20) { nextStatus in
                                Task {
                                    await coordinator.toggleTaskStatus(anchorID: task.anchorID, to: nextStatus)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(FocalTypography.body)
                                    .foregroundStyle(
                                        task.status == .done || task.status == .canceled
                                            ? FocalColorPalette.tertiaryText.color
                                            : FocalColorPalette.primaryText.color
                                    )
                                    .strikethrough(task.status == .done || task.status == .canceled)
                                if let priority = task.meta.priority {
                                    BorderlessPill.priority(priority)
                                }
                            }
                            Spacer(minLength: 4)
                            if task.meta.isPrivate {
                                BorderlessPill.tag("#private")
                            }
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isHighlighted
                                        ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                        : Color.clear
                                )
                        )
                    }
                }
            }
        }
    }

    private var presetChipItems: [FilterChipItem<String>] {
        coordinator.viewPresets.map { spec in
            FilterChipItem(id: spec.id, title: spec.title)
        }
    }

    private func openFolder(_ url: URL) {
        let _ = url.startAccessingSecurityScopedResource()
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeID = url.lastPathComponent.lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let busURL = base
            .appendingPathComponent("Focal/sync-buses", isDirectory: true)
            .appendingPathComponent(safeID.isEmpty ? "ios-space" : safeID, isDirectory: true)
        let space = SpaceDescriptor(
            id: safeID.isEmpty ? "ios-space" : safeID,
            name: url.lastPathComponent,
            repoPath: url.standardizedFileURL.path,
            syncBusPath: busURL.path,
            isDefault: true
        )
        Task {
            await coordinator.openSpace(space)
        }
    }
}
#endif
