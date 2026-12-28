#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Action callbacks injected into `FocalMacMTableEmptyStateView` from `MacWorkspaceView`.
struct FocalMacEmptyStateActions {
    var alternatePresets: [ViewSpec] = []
    var onClearSearch: (() -> Void)?
    var onClearProject: (() -> Void)?
    var onSelectPreset: ((ViewSpec) -> Void)?
}

/// Clear empty-state overlay shown inside the MTable canvas when a sidebar preset,
/// project filter, or search query matches 0 rows, guiding the user to switch presets or reset.
struct FocalMacMTableEmptyStateView: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    let actions: FocalMacEmptyStateActions
    @Environment(\.colorScheme) private var colorScheme

    private var viewSpec: ViewSpec? { controller.sidebarFilterContext.viewSpec }
    private var searchQuery: String { controller.sidebarFilterContext.searchQuery }
    private var projectPath: String? { controller.sidebarFilterContext.projectPath }
    private var alternatePresets: [ViewSpec] { actions.alternatePresets }
    private var onClearSearch: (() -> Void)? { actions.onClearSearch }
    private var onClearProject: (() -> Void)? { actions.onClearProject }
    private var onSelectPreset: ((ViewSpec) -> Void)? { actions.onSelectPreset }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: viewSpec?.iconName ?? "tray")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(FocalColorPalette.tertiaryText.color)

            VStack(spacing: 4) {
                Text(headline)
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Text(subtitle)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 8) {
                if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let onClearSearch {
                    Button(action: onClearSearch) {
                        Label("清空搜索", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                if let projectPath, !projectPath.isEmpty, let onClearProject {
                    Button(action: onClearProject) {
                        Label("切到全部任务", systemImage: "tray.full")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                if let onSelectPreset {
                    ForEach(alternatePresets.prefix(3), id: \.id) { preset in
                        Button {
                            onSelectPreset(preset)
                        } label: {
                            Label("切到\(preset.displayTitle)", systemImage: preset.iconName)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme).opacity(0.96))
    }

    private var headline: String {
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "未找到匹配“\(searchQuery)”的任务"
        }
        if let spec = viewSpec {
            return "「\(spec.displayTitle)」暂无匹配任务"
        }
        if let projectPath, !projectPath.isEmpty {
            return "项目“\(projectPath)”暂无任务"
        }
        return "当前筛选条件暂无匹配任务"
    }

    private var subtitle: String {
        if let spec = viewSpec {
            return "当前规则：\(spec.ruleSummary)。可切换其他视图预设或调整筛选条件。"
        }
        return "可尝试清空搜索、切换项目或改选侧边栏其他视图预设。"
    }
}
#endif
