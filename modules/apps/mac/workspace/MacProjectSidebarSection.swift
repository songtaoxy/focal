#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

private struct FlatProjectRow: Identifiable {
    let node: ProjectHierarchyNode
    let depth: Int
    var id: String { node.id }
}

/// Safe flattened recursive project hierarchy section avoiding macOS 15 `List` + `OutlineGroup` collapse bugs.
struct MacProjectSidebarSection: View {
    @ObservedObject var coordinator: AppCoordinator
    let nodes: [ProjectHierarchyNode]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @State private var expandedPaths: Set<String> = []
    @State private var seenRootPaths: Set<String> = []

    private var vaultSwitcherBar: some View {
        Menu {
            Section("切换 Vault") {
                ForEach(coordinator.registeredVaults) { vault in
                    Button {
                        Task { await coordinator.switchVault(id: vault.id) }
                    } label: {
                        if vault.id == coordinator.activeVault?.id {
                            Label(vault.name, systemImage: "checkmark")
                        } else {
                            Text(vault.name)
                        }
                    }
                }
            }
            Divider()
            Button {
                coordinator.presentCreateProject(parentPath: nil)
            } label: {
                Label("新建项目（focal_project.md）…", systemImage: "folder.badge.plus")
            }
            Button {
                openSettings()
            } label: {
                Label("库与目录设置…", systemImage: "gearshape")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "externaldrive.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(FocalColorPalette.accent.color)
                Text(coordinator.activeVault?.name ?? "选择 Vault")
                    .font(FocalTypography.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.12 : 0.08))
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .padding(.bottom, 6)
        .help("快速切换 Vault 或管理目录")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !coordinator.registeredVaults.isEmpty {
                vaultSwitcherBar
            }

            HStack(spacing: 4) {
                Text("项目层级")
                    .font(FocalTypography.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                Spacer()
                Button {
                    coordinator.presentCreateProject(parentPath: nil)
                } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 11))
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
                .buttonStyle(.plain)
                .help("新建顶级项目（focal_project.md）")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            allProjectsRow

            ForEach(flattenedRows) { row in
                projectRow(for: row)
            }
        }
        .onAppear { expandNewRoots(in: nodes) }
        .onChange(of: nodes) { _, next in expandNewRoots(in: next) }
    }

    private var flattenedRows: [FlatProjectRow] {
        var rows: [FlatProjectRow] = []
        func append(_ list: [ProjectHierarchyNode], depth: Int) {
            for node in list {
                rows.append(FlatProjectRow(node: node, depth: depth))
                if let children = node.children, !children.isEmpty, expandedPaths.contains(node.projectPath) {
                    append(children, depth: depth + 1)
                }
            }
        }
        append(nodes, depth: 0)
        return rows
    }

    private var allProjectsRow: some View {
        let isSelected = coordinator.selectedProjectPath == nil
        return Button {
            coordinator.selectProject(path: nil)
        } label: {
            HStack(spacing: 6) {
                Color.clear.frame(width: 14, height: 14)
                Image(systemName: "tray.2")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text("全部项目")
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selectionBackground(isSelected))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func projectRow(for row: FlatProjectRow) -> some View {
        let node = row.node
        let isSelected = coordinator.selectedProjectPath == node.projectPath
        let hasChildren = !(node.children?.isEmpty ?? true)
        let isExpanded = expandedPaths.contains(node.projectPath)
        return HStack(spacing: 4) {
            if hasChildren {
                Button {
                    toggleExpand(node.projectPath)
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .frame(width: 14, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 14, height: 16)
            }

            Button {
                coordinator.selectProject(path: node.projectPath)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: hasChildren && isExpanded ? "folder.fill" : "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.tertiaryText.color)
                    Text(node.title)
                        .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    Spacer()
                    Text("\(node.taskCount)")
                        .font(FocalTypography.numericCaption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                coordinator.presentCreateProject(parentPath: node.projectPath)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
            .help("新建子项目")
        }
        .padding(.leading, 8 + CGFloat(row.depth) * 12)
        .padding(.trailing, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selectionBackground(isSelected))
        )
        .contextMenu {
            Button("新建子项目…") {
                coordinator.presentCreateProject(parentPath: node.projectPath)
            }
            Button("在此项目新建任务…") {
                coordinator.presentCreateTask(inProject: node.projectPath)
            }
        }
    }

    private func toggleExpand(_ path: String) {
        if expandedPaths.contains(path) {
            expandedPaths.remove(path)
        } else {
            expandedPaths.insert(path)
        }
    }

    private func expandNewRoots(in list: [ProjectHierarchyNode]) {
        for root in list where !seenRootPaths.contains(root.projectPath) {
            seenRootPaths.insert(root.projectPath)
            if !(root.children?.isEmpty ?? true) {
                expandedPaths.insert(root.projectPath)
            }
        }
    }

    private func selectionBackground(_ isSelected: Bool) -> Color {
        isSelected
            ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
            : Color.clear
    }
}
#endif
