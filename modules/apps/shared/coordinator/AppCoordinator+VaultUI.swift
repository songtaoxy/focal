import FocalCore
import Foundation

/// UI-facing Vault directory and global filter actions triggering immediate background rescan.
@MainActor
public extension AppCoordinator {
    func resolvedClipTargetMount(
        for vault: VaultDescriptor,
        store: VaultRegistryStore = VaultRegistryStore()
    ) -> VaultFolderMount? {
        store.clipTargetMount(for: vault)
    }

    func resolvedClipTargetURL(
        for vault: VaultDescriptor,
        store: VaultRegistryStore = VaultRegistryStore()
    ) -> URL? {
        store.clipTargetURL(for: vault)
    }

    func refreshVaultMountStates(
        for vault: VaultDescriptor? = nil,
        store: VaultRegistryStore = VaultRegistryStore()
    ) {
        guard let target = vault ?? activeVault else {
            vaultMountStates = [:]
            return
        }
        vaultMountStates = store.mountBookmarkStates(for: target)
    }

    func renameVaultMount(
        vaultID: String,
        mountID: String,
        newName: String,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.renameMount(vaultID: vaultID, mountID: mountID, newName: newName)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID {
                activeVault = updated
                activeSpace = updated.toSpaceDescriptor()
            }
        } catch {
            presentError(error)
        }
    }

    func setVaultPrimaryMount(
        vaultID: String,
        mountID: String,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.setPrimaryMount(vaultID: vaultID, mountID: mountID)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID {
                await rescanUpdatedActiveVault(updated, store: store)
            }
        } catch {
            presentError(error)
        }
    }

    func setVaultClipTargetMount(
        vaultID: String,
        mountID: String,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.setClipTargetMount(vaultID: vaultID, mountID: mountID)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID {
                activeVault = updated
                if let mount = store.clipTargetMount(for: updated), !mount.path.isEmpty {
                    let mountURL = store.resolveMount(vaultID: updated.id, mount: mount).url
                        ?? URL(fileURLWithPath: mount.path, isDirectory: true)
                    _ = try? await ClipVaultService.shared.setActiveVaultClipTarget(
                        vaultID: updated.id,
                        mountID: mount.id,
                        mountURL: mountURL,
                        clipSubdirectory: updated.clipSubdirectory,
                        isICloudBacked: mount.isICloudBacked,
                        saveBookmark: false,
                        alreadyAccessing: true
                    )
                }
                await refreshClipRecords()
            }
        } catch {
            presentError(error)
        }
    }

    func updateGlobalVaultFilterConfig(
        _ config: VaultFilterConfig,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        let normalized = config.normalized()
        store.setGlobalFilterConfig(normalized)
        vaultFilterConfig = normalized
        if let current = activeVault {
            await rescanUpdatedActiveVault(current, store: store)
        }
    }

    private func rescanUpdatedActiveVault(_ vault: VaultDescriptor, store: VaultRegistryStore) async {
        activeVault = vault
        activeSpace = vault.toSpaceDescriptor()
        vaultMountStates = store.mountBookmarkStates(for: vault)
        if let mount = store.clipTargetMount(for: vault), !mount.path.isEmpty {
            let mountURL = store.resolveMount(vaultID: vault.id, mount: mount).url
                ?? URL(fileURLWithPath: mount.path, isDirectory: true)
            _ = try? await ClipVaultService.shared.setActiveVaultClipTarget(
                vaultID: vault.id,
                mountID: mount.id,
                mountURL: mountURL,
                clipSubdirectory: vault.clipSubdirectory,
                isICloudBacked: mount.isICloudBacked,
                saveBookmark: false,
                alreadyAccessing: true
            )
        }
        guard let session = activeSession else { return }
        do {
            let scan = try await session.updateVaultConfiguration(vault, globalFilterConfig: vaultFilterConfig)
            vaultDiagnostics = scan.diagnostics
            await refreshActiveView()
            await refreshClipRecords()
        } catch {
            presentError(error)
        }
    }
}
