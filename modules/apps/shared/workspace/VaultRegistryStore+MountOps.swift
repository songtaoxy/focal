import FocalCore
import Foundation

/// Additional mount mutation helpers backing Vault settings UI (rename alias, switch primary write mount,
/// and query explicit clip target mount ID).
public extension VaultRegistryStore {
    func clipTargetMountID(for vaultID: String) -> String? {
        loadState().clipTargetMountIDByVaultID[vaultID]
    }

    @discardableResult
    func renameMount(vaultID: String, mountID: String, newName: String) throws -> VaultDescriptor {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw VaultRegistryError.emptyName }
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        let existing = state.vaults[idx]
        guard let mIdx = existing.mounts.firstIndex(where: { $0.id == mountID }) else {
            throw VaultRegistryError.mountNotFound(vaultID: vaultID, mountID: mountID)
        }
        var mounts = existing.mounts
        let old = mounts[mIdx]
        mounts[mIdx] = VaultFolderMount(
            id: old.id,
            name: clean,
            path: old.path,
            isPrimary: old.isPrimary,
            isReadOnly: old.isReadOnly,
            isICloudBacked: old.isICloudBacked,
            bookmarkKey: old.bookmarkKey
        )
        let updated = VaultDescriptor(
            id: existing.id,
            name: existing.name,
            mounts: mounts,
            clipSubdirectory: existing.clipSubdirectory,
            syncBusPath: existing.syncBusPath,
            filterConfig: existing.filterConfig,
            isDefault: existing.isDefault
        )
        state.vaults[idx] = updated
        saveState(state)
        try? syncSharedConfigToDisk(for: updated)
        return updated
    }

    @discardableResult
    func setPrimaryMount(vaultID: String, mountID: String) throws -> VaultDescriptor {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        let existing = state.vaults[idx]
        guard existing.mounts.contains(where: { $0.id == mountID }) else {
            throw VaultRegistryError.mountNotFound(vaultID: vaultID, mountID: mountID)
        }
        let mounts = existing.mounts.map { mount in
            VaultFolderMount(
                id: mount.id,
                name: mount.name,
                path: mount.path,
                isPrimary: mount.id == mountID,
                isReadOnly: mount.id == mountID ? false : mount.isReadOnly,
                isICloudBacked: mount.isICloudBacked,
                bookmarkKey: mount.bookmarkKey
            )
        }
        let updated = VaultDescriptor(
            id: existing.id,
            name: existing.name,
            mounts: mounts,
            clipSubdirectory: existing.clipSubdirectory,
            syncBusPath: existing.syncBusPath,
            filterConfig: existing.filterConfig,
            isDefault: existing.isDefault
        )
        state.vaults[idx] = updated
        saveState(state)
        try? syncSharedConfigToDisk(for: updated)
        return updated
    }
}
