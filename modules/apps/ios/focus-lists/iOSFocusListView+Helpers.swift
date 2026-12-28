#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Extracted empty-state card, navigation metadata, and selection sync helpers for `iOSFocusListView`.
extension iOSFocusListView {
    var emptyStateCard: some View {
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

    var navigationTitleText: String {
        if coordinator.isAnalyticsSelected { return "统计概览" }
        if let projectTitle = coordinator.selectedProjectTitle { return projectTitle }
        return coordinator.selectedViewSpec?.displayTitle ?? "全部任务"
    }

    var presetChipItems: [FilterChipItem<String>] {
        var items = coordinator.viewPresets.map { spec in
            FilterChipItem(id: spec.id, title: spec.displayTitle)
        }
        if coordinator.activeSpace != nil {
            items.append(FilterChipItem(id: Self.analyticsChipID, title: "统计概览"))
        }
        return items
    }

    func openFolder(_ url: URL) {
        Task {
            await coordinator.openAndRememberFolder(url)
        }
    }

    func syncSelectedChipFromCoordinator() {
        if coordinator.isAnalyticsSelected {
            selectedPresetID = Self.analyticsChipID
        } else if coordinator.selectedProjectPath != nil {
            selectedPresetID = ""
        } else if let id = coordinator.selectedViewSpec?.id {
            selectedPresetID = id
        }
    }
}
#endif
