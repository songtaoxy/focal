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
        let visibleNodes = ProjectHierarchyBuilder.excluding(
            directoryPath: coordinator.activeVault?.clipSubdirectory ?? VaultDescriptor.defaultClipSubdirectory,
            from: nodes
        )
        if !visibleNodes.isEmpty {
            SurfaceCard(tier: .tier1, padding: 12) {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        OutlineGroup(visibleNodes, children: \.children) { node in
                            let isSelected = !coordinator.isAnalyticsSelected && !coordinator.isClipVaultSelected && coordinator.selectedProjectPath == node.projectPath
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
