import FocalCore
import Foundation

/// Default Vault selection and last-active recovery helpers for `VaultRegistryStore`.
public extension VaultRegistryStore {
    func defaultVault() -> VaultDescriptor? {
        let state = loadState()
        return state.vaults.first(where: { $0.isDefault }) ?? state.vaults.first
    }

    @discardableResult
    func setDefaultVault(id: String) throws -> VaultDescriptor {
        var state = loadState()
        guard let targetIdx = state.vaults.firstIndex(where: { $0.id == id }) else {
            throw VaultRegistryError.vaultNotFound(id)
        }
        for idx in state.vaults.indices {
            let v = state.vaults[idx]
            let shouldBeDefault = (v.id == id)
            guard v.isDefault != shouldBeDefault else { continue }
            state.vaults[idx] = VaultDescriptor(
                id: v.id, name: v.name, mounts: v.mounts,
                clipSubdirectory: v.clipSubdirectory, syncBusPath: v.syncBusPath,
                filterConfig: v.filterConfig, isDefault: shouldBeDefault
            )
        }
        saveState(state)
        return state.vaults[targetIdx]
    }

    func lastActiveVaultID() -> String? {
        loadState().lastActiveVaultID ?? defaults.string(forKey: Self.lastActiveVaultKey)
    }

    func lastActiveVault() -> VaultDescriptor? {
        let state = loadState()
        if let id = state.lastActiveVaultID, let match = state.vaults.first(where: { $0.id == id }) {
            return match
        }
        return state.vaults.first(where: { $0.isDefault }) ?? state.vaults.first
    }

    func setLastActiveVault(id: String?) {
        var state = loadState()
        state.lastActiveVaultID = id
        saveState(state)
    }
}
