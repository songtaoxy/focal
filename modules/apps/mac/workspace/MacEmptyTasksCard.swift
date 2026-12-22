#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Differentiated empty-state onboarding card for search misses, empty workspaces, and empty view filters.
struct MacEmptyTasksCard: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                SurfaceCard(tier: .tier1, padding: 20) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            MacEmptyRollupBar(coordinator: coordinator)
        }
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private var content: some View {
        if coordinator.searchResults != nil {
            searchEmptyContent
        } else if let projectPath = coordinator.selectedProjectPath {
            selectedProjectEmptyContent(projectPath: projectPath)
        } else if (coordinator.analyticsReport?.totalCount ?? 0) == 0 {
            workspaceEmptyContent
        } else {
            filteredViewEmptyContent
        }
    }

    private func selectedProjectEmptyContent(projectPath: String) -> some View {
        let projectTitle = coordinator.selectedProjectTitle ?? projectPath
        let viewTitle = coordinator.selectedViewSpec?.title ?? "当前视图"
        return VStack(alignment: .leading, spacing: 12) {
            Label("项目“\(projectTitle)”在“\(viewTitle)”下暂无任务", systemImage: "folder")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Text("当前目录：`\(projectPath)`。系统仅识别标准目录（inbox/、areas/、archive/）内的 `<slug>--<id>.md` 任务文件，普通 `.md` 笔记不会作为项目展示。")
                .font(FocalTypography.body)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { coordinator.presentCreateTask(inProject: projectPath) } label: {
                    Label("在此项目新建任务", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                Button { coordinator.selectProject(path: nil) } label: {
                    Label("查看全部项目", systemImage: "tray.2")
                }
                .buttonStyle(.bordered)
                if let altSpec = alternateViewPresets.first {
                    Button { Task { await coordinator.selectView(altSpec) } } label: {
                        Label("切到“\(altSpec.title)”", systemImage: "arrow.right.circle")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var searchEmptyContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("未找到匹配“\(coordinator.activeSearchQuery)”的任务", systemImage: "magnifyingglass")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Text("可尝试清空搜索回到视图、切换其他视图预设，或直接新建任务。")
                .font(FocalTypography.body)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
            HStack(spacing: 10) {
                Button { coordinator.clearSearch() } label: {
                    Label("清空搜索", systemImage: "xmark.circle")
                }
                .buttonStyle(.borderedProminent)

                if let altSpec = alternateViewPresets.first {
                    Button {
                        coordinator.clearSearch()
                        Task { await coordinator.selectView(altSpec) }
                    } label: {
                        Label("切到“\(altSpec.title)”", systemImage: "list.bullet")
                    }
                    .buttonStyle(.bordered)
                }

                Button { coordinator.presentCreateTask() } label: {
                    Label("新建任务", systemImage: "plus.circle")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var workspaceEmptyContent: some View {
        let missingViewsOnly = coordinator.viewLoadIssues.isMissingViewsDirectoryOnly
        return VStack(alignment: .leading, spacing: 12) {
            Label("当前工作区暂无任务", systemImage: missingViewsOnly ? "folder.badge.plus" : "tray")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Text(
                missingViewsOnly
                    ? "当前目录尚未初始化路径 C 目录结构。你可以新建首个任务（落盘 inbox/<slug>--<id>.md），或一键初始化 inbox/、areas/、archive/ 与 views/ 预设。"
                    : "工作区中尚未录入任何任务。你可以新建首个任务（落盘 inbox/<slug>--<id>.md），或幂等初始化缺失的标准目录与视图预设。"
            )
            .font(FocalTypography.body)
            .foregroundStyle(FocalColorPalette.secondaryText.color)
            .fixedSize(horizontal: false, vertical: true)

            if !coordinator.includePrivate {
                Text("提示：当前已隐藏 #private 任务，开启侧栏开关后可重新统计。")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }

            HStack(spacing: 10) {
                Button { coordinator.presentCreateTask() } label: {
                    Label("新建首个任务", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task { await coordinator.initializeWorkspace() }
                } label: {
                    Label("初始化工作区", systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.isLoading)

                if coordinator.hasLegacyInboxFile {
                    Button {
                        Task { _ = await coordinator.migrateLegacyInboxToPathC() }
                    } label: {
                        Label("迁移历史 inbox.md", systemImage: "arrow.triangle.branch")
                    }
                    .buttonStyle(.bordered)
                    .disabled(coordinator.isLoading)
                }

                if coordinator.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private var filteredViewEmptyContent: some View {
        let total = coordinator.analyticsReport?.totalCount ?? 0
        let title = coordinator.selectedViewSpec?.title ?? "当前视图"
        return VStack(alignment: .leading, spacing: 12) {
            Label("“\(title)”下暂无匹配任务", systemImage: "line.3.horizontal.decrease.circle")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Text("工作区共有 \(total) 条任务，当前筛选条件未命中。可切换其他视图预设或新建任务。")
                .font(FocalTypography.body)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                ForEach(alternateViewPresets.prefix(2), id: \.id) { spec in
                    Button {
                        Task { await coordinator.selectView(spec) }
                    } label: {
                        Label("切到“\(spec.title)”", systemImage: "arrow.right.circle")
                    }
                    .buttonStyle(.bordered)
                }

                Button { coordinator.presentCreateTask() } label: {
                    Label("新建任务", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var alternateViewPresets: [ViewSpec] {
        coordinator.viewPresets.filter { $0.id != coordinator.selectedViewSpec?.id }
    }
}
#endif
