#if os(macOS)
import AppKit
import FocalCore
import SwiftUI

/// Native grouped macOS Settings pane for managing multi-vault definitions, mounted folders,
/// bookmark authorization, primary write / clip target routing, alias renaming, and Finder access.
struct VaultDirectoriesSettingsPane: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var renamingMountID: String?
    @State private var mountAliasDraft: String = ""
    @State private var isRenamingVault: Bool = false
    @State private var vaultNameDraft: String = ""
    @State private var isCreateSheetPresented: Bool = false
    @State private var pendingDeleteVault: VaultDescriptor?
    @State private var pendingUnmount: (vaultID: String, mount: VaultFolderMount)?
    @State private var clipSubdirectoryDraft: String = ""

    private var activeVault: VaultDescriptor? {
        coordinator.activeVault ?? coordinator.registeredVaults.first
    }

    var body: some View {
        Form {
            vaultSelectionSection
            if let vault = activeVault {
                mountedFoldersSection(vault: vault)
                clipAndDiagnosticsSection(vault: vault)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("库与目录")
        .sheet(isPresented: $isCreateSheetPresented) {
            CreateVaultSheetView(coordinator: coordinator)
        }
        .confirmationDialog(
            "确认删除 Vault「\(pendingDeleteVault?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDeleteVault != nil },
                set: { if !$0 { pendingDeleteVault = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("移除库记录（不删除磁盘文件）", role: .destructive) {
                if let target = pendingDeleteVault {
                    pendingDeleteVault = nil
                    Task { await coordinator.deleteVault(id: target.id) }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteVault = nil }
        } message: {
            Text("仅移除 Focal 中的多库注册与权限书签，本地或 iCloud 中的 Markdown 文件不会被删除。")
        }
        .confirmationDialog(
            "确认卸载目录「\(pendingUnmount?.mount.name ?? "")」？",
            isPresented: Binding(
                get: { pendingUnmount != nil },
                set: { if !$0 { pendingUnmount = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("卸载目录", role: .destructive) {
                if let pending = pendingUnmount {
                    pendingUnmount = nil
                    Task { await coordinator.removeVaultMount(vaultID: pending.vaultID, mountID: pending.mount.id) }
                }
            }
            Button("取消", role: .cancel) { pendingUnmount = nil }
        } message: {
            Text("卸载后将停止扫描该目录，磁盘上的文件不会被删除。")
        }
        .onAppear { syncDrafts() }
        .onChange(of: activeVault?.id) { _, _ in syncDrafts() }
        .onChange(of: activeVault?.clipSubdirectory) { _, next in
            if let next, next != clipSubdirectoryDraft { clipSubdirectoryDraft = next }
        }
    }

    private var vaultSelectionSection: some View {
        Section {
            if coordinator.registeredVaults.isEmpty {
                LabeledContent("当前状态") {
                    Text("尚未注册任何 Vault，点击下方新建库")
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("当前库", selection: Binding(
                    get: { activeVault?.id ?? "" },
                    set: { nextID in
                        guard !nextID.isEmpty, nextID != activeVault?.id else { return }
                        Task { await coordinator.switchVault(id: nextID) }
                    }
                )) {
                    ForEach(coordinator.registeredVaults) { vault in
                        let suffix = vault.isDefault ? " · 默认" : ""
                        Text("\(vault.name)（\(vault.mounts.count) 个目录）\(suffix)").tag(vault.id)
                    }
                }
            }

            if let vault = activeVault {
                if isRenamingVault {
                    HStack(spacing: 8) {
                        TextField("Vault 名称", text: $vaultNameDraft)
                            .onSubmit { commitVaultRename(vault) }
                        Button("保存") { commitVaultRename(vault) }
                            .disabled(vaultNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("取消") { isRenamingVault = false }
                    }
                } else {
                    LabeledContent("库标识") {
                        HStack(spacing: 8) {
                            Text(vault.id)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            if vault.isDefault {
                                Text("启动默认")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                            } else {
                                Button("设为默认") {
                                    Task { await coordinator.setDefaultVault(id: vault.id) }
                                }
                                .controlSize(.small)
                            }
                            Button("重命名库") {
                                vaultNameDraft = vault.name
                                isRenamingVault = true
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Button { isCreateSheetPresented = true } label: {
                    Label("新建库…", systemImage: "externaldrive.badge.plus")
                }
                Spacer()
                if let vault = activeVault {
                    Button("删除此库", role: .destructive) { pendingDeleteVault = vault }
                }
            }
        } header: {
            Text("Vault 选择与管理")
        } footer: {
            Text("每个 Vault 拥有独立的本地 SQLite 索引（vault_<id>.sqlite）与过滤策略。")
        }
    }

    private func mountedFoldersSection(vault: VaultDescriptor) -> some View {
        let clipTargetID = coordinator.resolvedClipTargetMount(for: vault)?.id
        return Section {
            ForEach(vault.mounts) { mount in
                VaultMountRowView(
                    coordinator: coordinator,
                    vault: vault,
                    mount: mount,
                    isClipTarget: mount.id == clipTargetID,
                    renamingMountID: $renamingMountID,
                    mountAliasDraft: $mountAliasDraft,
                    onRequestUnmount: { pendingUnmount = (vault.id, mount) }
                )
            }
            HStack(spacing: 8) {
                Button { addFolders(to: vault, preferICloud: false) } label: {
                    Label("添加本地目录…", systemImage: "folder.badge.plus")
                }
                Button { addFolders(to: vault, preferICloud: true) } label: {
                    Label("添加 iCloud 目录…", systemImage: "icloud.and.arrow.down")
                }
                Spacer()
                Button("刷新连接状态") { coordinator.refreshVaultMountStates(for: vault) }
            }
        } header: {
            Text("已挂载目录（\(vault.mounts.count)）")
        } footer: {
            Text("同一库可挂载多个本地或 iCloud 目录；安全作用域书签仅保存在本机。")
        }
    }

    private func clipAndDiagnosticsSection(vault: VaultDescriptor) -> some View {
        Section("剪藏子路径与索引诊断") {
            HStack {
                TextField("剪藏子目录", text: $clipSubdirectoryDraft)
                    .font(.body.monospaced())
                    .onSubmit { commitClipSubdirectory(vault) }
                Button("应用") { commitClipSubdirectory(vault) }
                    .controlSize(.small)
                    .disabled(VaultDescriptor.normalizeSubdirectory(clipSubdirectoryDraft) == vault.clipSubdirectory)
            }
            if let url = coordinator.resolvedClipTargetURL(for: vault) {
                LabeledContent("实际剪藏路径") {
                    Text(url.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            LabeledContent("最近扫描诊断") {
                Text(coordinator.vaultDiagnostics.isEmpty ? "无异常" : "\(coordinator.vaultDiagnostics.count) 项提示")
                    .foregroundStyle(coordinator.vaultDiagnostics.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
        }
    }

    private func syncDrafts() {
        clipSubdirectoryDraft = activeVault?.clipSubdirectory ?? VaultDescriptor.defaultClipSubdirectory
        if let vault = activeVault { coordinator.refreshVaultMountStates(for: vault) }
    }

    private func commitVaultRename(_ vault: VaultDescriptor) {
        let trimmed = vaultNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isRenamingVault = false
        Task { await coordinator.renameVault(id: vault.id, newName: trimmed) }
    }

    private func commitClipSubdirectory(_ vault: VaultDescriptor) {
        let normalized = VaultDescriptor.normalizeSubdirectory(clipSubdirectoryDraft)
        clipSubdirectoryDraft = normalized
        Task { await coordinator.updateVaultClipSubdirectory(vaultID: vault.id, subdirectory: normalized) }
    }

    private func addFolders(to vault: VaultDescriptor, preferICloud: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "挂载到 \(vault.name)"
        if preferICloud {
            let icloudRoot = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
            if FileManager.default.fileExists(atPath: icloudRoot.path) {
                panel.directoryURL = icloudRoot
            }
        }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let urls = panel.urls
        Task {
            for url in urls {
                let isICloud = preferICloud || url.path.contains("Mobile Documents")
                await coordinator.addVaultMount(vaultID: vault.id, folderURL: url, isICloudBacked: isICloud)
            }
        }
    }
}
#endif
