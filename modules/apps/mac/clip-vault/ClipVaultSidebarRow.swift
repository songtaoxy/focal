#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Sidebar entry under "概览" navigating to the shared iCloud Clip Vault browser.
struct ClipVaultSidebarRow: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isSelected = coordinator.isClipVaultSelected
        Button {
            Task { await coordinator.selectClipVault() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text("iCloud 摘录")
                    .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                    .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                Spacer()
                if coordinator.clipVaultPendingCount > 0 {
                    Text("\(coordinator.clipVaultPendingCount)")
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.accent.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(
                                FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.12)
                            )
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
                            : Color.clear
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
