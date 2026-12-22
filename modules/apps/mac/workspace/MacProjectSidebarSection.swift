#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Recursive project hierarchy section backed by `OutlineGroup` for arbitrary-depth folders.
struct MacProjectSidebarSection: View {
    @ObservedObject var coordinator: AppCoordinator
    let nodes: [ProjectHierarchyNode]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Section("项目层级") {
            allProjectsRow
            OutlineGroup(nodes, children: \.children) { node in
                projectRow(for: node)
            }
        }
    }

    private var allProjectsRow: some View {
        let isSelected = coordinator.selectedProjectPath == nil
        return Button {
            coordinator.selectProject(path: nil)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "tray.2")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text("全部项目")
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selectionBackground(isSelected))
    }

    private func projectRow(for node: ProjectHierarchyNode) -> some View {
        let isSelected = coordinator.selectedProjectPath == node.projectPath
        return Button {
            coordinator.selectProject(path: node.projectPath)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: node.children == nil ? "doc.text" : "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.tertiaryText.color)
                Text(node.title)
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                Spacer()
                Text("\(node.taskCount)")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(selectionBackground(isSelected))
    }

    private func selectionBackground(_ isSelected: Bool) -> Color {
        isSelected
            ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
            : Color.clear
    }
}
#endif
