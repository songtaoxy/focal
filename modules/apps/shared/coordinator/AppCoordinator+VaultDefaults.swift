import FocalCore
import Foundation

/// Default-vault selection and reuse-or-create helpers extracted from `AppCoordinator+Vaults`.
@MainActor
public extension AppCoordinator {
    /// Reuses an existing vault whose primary mount matches `primaryFolderURL`, otherwise creates and opens one.
    @discardableResult
    func openOrCreateVault(
        name: String,
        primaryFolderURL: URL,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async -> VaultDescriptor? {
        let canonicalPath = primaryFolderURL.resolvingSymlinksInPath().standardizedFileURL.path
        if let existing = store.allVaults().first(where: { vault in
            guard let primary = vault.primaryMount else { return false }
            return URL(fileURLWithPath: primary.path).resolvingSymlinksInPath().standardizedFileURL.path == canonicalPath
        }) {
            if let primary = existing.primaryMount,
               !store.resolveMount(vaultID: existing.id, mount: primary).state.isUsable {
                _ = try? store.saveMountBookmark(
                    vaultID: existing.id,
                    mountID: primary.id,
                    bookmarkKey: primary.bookmarkKey,
                    folderURL: primaryFolderURL
                )
            }
            await openVault(existing, store: store)
            return existing
        }
        return await createVault(name: name, primaryFolderURL: primaryFolderURL, store: store)
    }

    func setDefaultVault(id: String, store: VaultRegistryStore = VaultRegistryStore()) async {
        do {
            let updated = try store.setDefaultVault(id: id)
            registeredVaults = store.allVaults()
            if activeVault?.id == id {
                activeVault = updated
                activeSpace = updated.toSpaceDescriptor()
            }
        } catch {
            presentError(error)
        }
    }
}
