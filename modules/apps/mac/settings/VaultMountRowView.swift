#if os(macOS)
import AppKit
import FocalCore
import SwiftUI

/// Single mounted folder row for `VaultDirectoriesSettingsPane` with status indicator,
/// inline alias rename, reauthorize button, and primary/clip target/Finder/unmount actions.
struct VaultMountRowView: View {
    @ObservedObject var coordinator: AppCoordinator
    let vault: VaultDescriptor
    let mount: VaultFolderMount
    let isClipTarget: Bool
    @Binding var renamingMountID: String?
    @Binding var mountAliasDraft: String
    let onRequestUnmount: () -> Void

    private var state: VaultMountBookmarkState {
        coordinator.vaultMountStates[mount.id] ?? .missingBookmark
    }

    private var healthy: Bool { state.isUsable }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(healthy ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(healthy ? "已连接" : "需要处理")

                if renamingMountID == mount.id {
                    renameControls
                } else {
                    displayControls
                }
            }
            HStack(spacing: 8) {
                Text(mount.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(statusLabel(state))
                    .font(.caption2)
                    .foregroundStyle(healthy ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var renameControls: some View {
        TextField("目录显示别名", text: $mountAliasDraft)
            .onSubmit { commitRename() }
        Button("确定") { commitRename() }
            .controlSize(.small)
            .disabled(mountAliasDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button("取消") { renamingMountID = nil }
            .controlSize(.small)
    }

    @ViewBuilder
    private var displayControls: some View {
        Text(mount.name).font(.body.weight(.medium)).lineLimit(1)
        if mount.isPrimary { statusTag("主写入", tint: .blue) }
        if isClipTarget { statusTag("剪藏", tint: .indigo) }
        if mount.isReadOnly { statusTag("只读", tint: .gray) }
        if mount.isICloudBacked { statusTag("iCloud", tint: .teal) }
        Spacer()
        if !healthy {
            Button("重新授权") { reauthorize() }
                .controlSize(.small)
                .tint(.orange)
        }
        actionMenu
    }

    private var actionMenu: some View {
        Menu {
            Button("在 Finder 中打开") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: mount.path, isDirectory: true)])
            }
            Button("重命名别名…") {
                mountAliasDraft = mount.name
                renamingMountID = mount.id
            }
            Divider()
            if !mount.isPrimary {
                Button("设为主写入目录") {
                    Task { await coordinator.setVaultPrimaryMount(vaultID: vault.id, mountID: mount.id) }
                }
            }
            if !isClipTarget && !mount.isReadOnly {
                Button("设为剪藏目标目录") {
                    Task { await coordinator.setVaultClipTargetMount(vaultID: vault.id, mountID: mount.id) }
                }
            }
            Divider()
            Button("卸载目录", role: .destructive, action: onRequestUnmount)
                .disabled(vault.mounts.count <= 1)
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func statusTag(_ text: String, tint: Color) -> some View {
        Text(text).font(.caption2.weight(.medium)).foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func statusLabel(_ state: VaultMountBookmarkState) -> String {
        switch state {
        case .authorized: return "已授权"
        case .staleRefreshed: return "书签已自动刷新"
        case .needsReauthorization: return "需重新授权"
        case .missingBookmark: return "待绑定书签"
        case .missingDirectory: return "目录不存在"
        }
    }

    private func commitRename() {
        let trimmed = mountAliasDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        renamingMountID = nil
        Task { await coordinator.renameVaultMount(vaultID: vault.id, mountID: mount.id, newName: trimmed) }
    }

    private func reauthorize() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "重新授权"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await coordinator.reauthorizeVaultMount(vaultID: vault.id, mountID: mount.id, folderURL: url) }
    }
}
#endif
