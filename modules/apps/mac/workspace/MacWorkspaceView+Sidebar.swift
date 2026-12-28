#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Sidebar search, overview, preset navigation, and privacy toggle subviews for `MacWorkspaceView`.
extension MacWorkspaceView {
    var sidebarContent: some View {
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
                        ClipVaultSidebarRow(coordinator: coordinator)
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

    func sidebarSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(FocalTypography.caption).fontWeight(.semibold)
                .foregroundStyle(FocalColorPalette.tertiaryText.color).padding(.horizontal, 8).padding(.bottom, 2)
            content()
        }
    }

    func presetRow(for spec: ViewSpec) -> some View {
        let isSelected = !coordinator.isAnalyticsSelected && !coordinator.isClipVaultSelected && coordinator.selectedProjectPath == nil && coordinator.selectedViewSpec?.id == spec.id
        let count = mtableController.matchingRowCount(
            for: spec,
            projectPath: nil,
            searchQuery: coordinator.activeSearchQuery,
            includePrivate: coordinator.includePrivate,
            fallbackTasks: coordinator.snapshot?.tasks ?? []
        )
        return Button { Task { await coordinator.selectView(spec) } } label: {
            HStack(spacing: 7) {
                Image(systemName: spec.iconName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                    .frame(width: 16, alignment: .center)
                Text(spec.displayTitle)
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(FocalTypography.caption.monospacedDigit())
                    .foregroundStyle(count > 0 ? (isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color) : FocalColorPalette.tertiaryText.color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.14) : FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
                    )
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                isSelected ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10) : Color.clear
            ))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(spec.displayTitle) — \(spec.ruleSummary)（当前命中 \(count) 条）")
    }

    var sidebarContextSyncKey: String {
        [
            coordinator.selectedViewSpec?.id ?? "",
            coordinator.selectedProjectPath ?? "",
            coordinator.activeSearchQuery,
            coordinator.includePrivate ? "1" : "0",
            coordinator.activeAnalyticsFilter?.filterID ?? "",
        ].joined(separator: "\u{1F}")
    }

    func syncMTableSidebarContext() {
        mtableController.syncSidebarContext(
            viewSpec: coordinator.selectedViewSpec,
            projectPath: coordinator.selectedProjectPath,
            searchQuery: coordinator.activeSearchQuery,
            includePrivate: coordinator.includePrivate,
            analyticsDrilldownFilter: coordinator.activeAnalyticsFilter
        )
    }

    var includePrivateBinding: Binding<Bool> {
        Binding(
            get: { coordinator.includePrivate },
            set: { newValue in Task { await coordinator.setIncludePrivate(newValue) } }
        )
    }
}
#endif
