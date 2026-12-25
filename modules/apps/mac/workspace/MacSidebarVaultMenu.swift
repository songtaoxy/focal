#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Top-of-sidebar Vault switcher menu marking the startup default and linking directly to Settings.
struct MacSidebarVaultMenu: View {
    @ObservedObject var coordinator: AppCoordinator
    let fallbackName: String
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Section("切换 Vault") {
                    ForEach(coordinator.registeredVaults) { vault in
                        Button {
                            Task { await coordinator.switchVault(id: vault.id) }
                        } label: {
                            let suffix = vault.isDefault ? "（默认）" : ""
                            if vault.id == coordinator.activeVault?.id {
                                Label("\(vault.name)\(suffix)", systemImage: "checkmark")
                            } else {
                                Text("\(vault.name)\(suffix)")
                            }
                        }
                    }
                }
                Divider()
                Button { openSettings() } label: {
                    Label("库与目录设置…", systemImage: "gearshape")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tray.full.fill")
                        .foregroundStyle(FocalColorPalette.accent.color)
                    Text(coordinator.activeVault?.name ?? fallbackName)
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .help("切换 Vault 或打开库与目录设置")
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }
}
#endif
