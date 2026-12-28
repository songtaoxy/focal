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
        if let filter = coordinator.activeAnalyticsFilter { return "统计联动 · \(filter.displayLabel)" }
        return coordinator.selectedViewSpec?.displayTitle ?? "全部任务"
    }

    @ViewBuilder
    func analyticsDrilldownBanner(filter: AnalyticsDrilldownFilter) -> some View {
        SurfaceCard(tier: .tier2, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(FocalColorPalette.accent.color)
                    Text("统计联动：\(filter.displayLabel)")
                        .font(FocalTypography.caption.weight(.semibold))
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    if let refMeta = analyticsFilterMetaText(filter) {
                        Text(refMeta)
                            .font(FocalTypography.numericMicro)
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.11))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(FocalColorPalette.accent.color.opacity(0.28), lineWidth: 1)
                )

                HStack(spacing: 8) {
                    Button {
                        FocalHaptics.playSelectionTick()
                        coordinator.clearAnalyticsDrilldown()
                    } label: {
                        Label("清除筛选", systemImage: "xmark.circle")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        FocalHaptics.playSelectionTick()
                        Task { await coordinator.returnToAnalytics() }
                    } label: {
                        Label("返回统计概览", systemImage: "chart.bar.xaxis")
                            .font(FocalTypography.caption)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
    }

    private func analyticsFilterMetaText(_ filter: AnalyticsDrilldownFilter) -> String? {
        guard let refDate = filter.referenceDate else { return nil }
        if case .completedOn = filter.kind { return nil }
        return "基准 \(refDate)"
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
        } else if coordinator.activeAnalyticsFilter != nil || coordinator.selectedProjectPath != nil {
            selectedPresetID = ""
        } else if let id = coordinator.selectedViewSpec?.id {
            selectedPresetID = id
        }
    }
}
#endif
