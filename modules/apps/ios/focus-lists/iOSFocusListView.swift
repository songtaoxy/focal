#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// iOS focus list shell reading `MTableKernel` projections and presenting `FocalRecordFormSheet`.
struct iOSFocusListView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var mtableSession: iOSFocalMTableSession
    @ObservedObject var wakeDetector: PasteboardWakeDetector
    @ObservedObject var clipController: iOSClipCapsuleController
    @Environment(\.colorScheme) private var colorScheme

    static let analyticsChipID = "__analytics__"

    @State var selectedPresetID: String = ViewSpec.defaultTodayFocus.id
    @State var isImportingRepo = false
    @State private var isNewProjectPresented = false
    @State private var isDonutSettingsPresented = false
    @State private var isListScrolling = false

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

                    if let filter = coordinator.activeAnalyticsFilter {
                        analyticsDrilldownBanner(filter: filter)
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

                    if let summary = mtableSession.baselineSummary {
                        FocalBaselineSummaryBannerView(summary: summary, availableBaselines: mtableSession.availableBaselines, onSelectBaseline: { mtableSession.selectBaseline(id: $0) })
                    }

                    if coordinator.activeSpace == nil {
                        emptyStateCard
                    } else if coordinator.isAnalyticsSelected {
                        iOSWorkspaceAnalyticsView(coordinator: coordinator)
                    } else {
                        iOSFocusTaskListSection(coordinator: coordinator, mtableSession: mtableSession)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .padding(.bottom, 128)
            }
            .onScrollPhaseChange { _, phase in isListScrolling = phase.isScrolling }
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

                    iOSVaultToolbarMenu(
                        coordinator: coordinator,
                        onOpenFolder: { isImportingRepo = true },
                        onCreateProject: { isNewProjectPresented = true }
                    )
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
            .sheet(isPresented: $isNewProjectPresented) {
                iOSNewProjectSheet(coordinator: coordinator)
            }
            .sheet(isPresented: $isDonutSettingsPresented) {
                NavigationStack {
                    FocalDonutSettingsView(store: .shared)
                        .navigationTitle("AI 模型与隐私")
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { isDonutSettingsPresented = false } } }
                }
            }
            .sheet(isPresented: $mtableSession.isDetailSheetPresented) {
                FocalRecordFormSheet(
                    bridge: mtableSession.recordFormBridge, showModeSwitcher: true,
                    onCopyText: { UIPasteboard.general.string = $0 },
                    onDone: { mtableSession.isDetailSheetPresented = false },
                    baselineBadge: mtableSession.badge(for: mtableSession.activeDetailRowID),
                    baselineTitle: mtableSession.baselineSummary?.baselineTitle
                )
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
                .onDisappear { Task { await mtableSession.recordFormBridge.commitDirtyAndSync() } }
            }
            .onChange(of: coordinator.selectedViewSpec?.id) { _, _ in
                syncSelectedChipFromCoordinator()
            }
            .onChange(of: coordinator.selectedProjectPath) { _, _ in
                syncSelectedChipFromCoordinator()
            }
            .onChange(of: coordinator.isAnalyticsSelected) { _, _ in
                syncSelectedChipFromCoordinator()
            }
            .onChange(of: coordinator.activeAnalyticsFilter) { _, _ in
                syncSelectedChipFromCoordinator()
            }
            .onChange(of: coordinator.pendingCaptureDraft) { _, draft in
                guard let draft, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if coordinator.activeSpace != nil && !coordinator.isCreateTaskPresented {
                    coordinator.presentCreateTask(inProject: "inbox")
                }
            }
            .onAppear { syncSelectedChipFromCoordinator() }
            .iosDonutAssistantSupport(coordinator: coordinator, isScrolling: isListScrolling)
            .iosClipCapsuleOverlay(
                coordinator: coordinator,
                wakeDetector: wakeDetector,
                clipController: clipController
            )
        }
    }
}
#endif
