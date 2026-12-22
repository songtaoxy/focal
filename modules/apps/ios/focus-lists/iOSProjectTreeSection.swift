#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Collapsible recursive project hierarchy card for iOS Focus Lists.
struct iOSProjectTreeSection: View {
    @ObservedObject var coordinator: AppCoordinator
    let nodes: [ProjectHierarchyNode]
    @State private var isExpanded = false

    var body: some View {
        if !nodes.isEmpty {
            SurfaceCard(tier: .tier1, padding: 12) {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            FocalHaptics.playSelectionTick()
                            coordinator.selectProject(path: nil)
                        } label: {
                            HStack {
                                Label("全部项目", systemImage: "tray.2")
                                    .font(coordinator.selectedProjectPath == nil ? FocalTypography.bodyMedium : FocalTypography.body)
                                    .foregroundStyle(coordinator.selectedProjectPath == nil ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)

                        OutlineGroup(nodes, children: \.children) { node in
                            let isSelected = coordinator.selectedProjectPath == node.projectPath
                            Button {
                                FocalHaptics.playSelectionTick()
                                coordinator.selectProject(path: node.projectPath)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: node.children == nil ? "doc.text" : "folder")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.tertiaryText.color)
                                    Text(node.title)
                                        .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                                    Spacer()
                                    Text("\(node.taskCount)")
                                        .font(FocalTypography.caption)
                                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    HStack {
                        Label("项目层级", systemImage: "folder.badge.gearshape")
                            .font(FocalTypography.bodyMedium)
                            .foregroundStyle(FocalColorPalette.primaryText.color)
                        Spacer()
                        if let path = coordinator.selectedProjectPath {
                            Text(path)
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.accent.color)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}
#endif
