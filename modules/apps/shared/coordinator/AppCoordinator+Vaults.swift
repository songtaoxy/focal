import FocalCore
import Foundation

/// Multi-vault lifecycle, last-active startup recovery, unified clip routing,
/// fast indexed clip browsing, and one-click clip-to-task promotion on `AppCoordinator`.
@MainActor
public extension AppCoordinator {
    private static var vaultScopeHolder = VaultSecurityScopeHolder()

    /// Migrates legacy workspace + clip vault on first upgrade, then restores `lastActiveVaultID`.
    @discardableResult
    func bootstrapVaults(
        store: VaultRegistryStore = VaultRegistryStore(),
        workspaceStore: WorkspaceBookmarkStore = WorkspaceBookmarkStore(),
        clipResolver: ClipVaultLocationResolver = ClipVaultLocationResolver(),
        deviceID: String = "local-device"
    ) async -> Bool {
        _ = store.migrateLegacyIfNeeded(workspaceStore: workspaceStore, clipResolver: clipResolver)
        vaultFilterConfig = store.globalFilterConfig()
        registeredVaults = store.allVaults()
        guard let last = store.lastActiveVault() else { return false }
        await openVault(last, store: store, deviceID: deviceID)
        return activeVault != nil
    }

    /// Opens a unified `VaultDescriptor`, reconciles `.focal/vault.json`, retains mount scopes,
    /// routes desktop & iOS clips to `clipTargetMount + clipSubdirectory`, and indexes into `vault_<id>.sqlite`.
    func openVault(
        _ vault: VaultDescriptor,
        store: VaultRegistryStore = VaultRegistryStore(),
        deviceID: String = "local-device",
        databaseURL: URL? = nil
    ) async {
        isLoading = true
        errorBannerMessage = nil
        if let previous = activeSession {
            await previous.close()
            activeSession = nil
        }

        let mountStates = Self.vaultScopeHolder.syncAccess(for: vault, registry: store)
        let reconciled = store.reconcileSharedConfig(for: vault)
        vaultMountStates = mountStates
        vaultFilterConfig = store.globalFilterConfig()
        store.setLastActiveVault(id: reconciled.id)
        registeredVaults = store.allVaults()

        await syncClipServiceTarget(for: reconciled, store: store)

        let resolvedDB = databaseURL ?? store.databaseURL(for: reconciled.id)
        do {
            let opened = try await SpaceSession.openVaultInBackground(
                vault: reconciled,
                globalFilterConfig: vaultFilterConfig,
                deviceID: deviceID,
                databaseURL: resolvedDB
            ) { [weak self] event in
                Task { @MainActor [weak self] in
                    await self?.handleSessionChange(event)
                }
            }
            activeSession = opened.session
            activeVault = reconciled
            activeSpace = reconciled.toSpaceDescriptor()
            viewPresets = opened.openResult.viewSpecs
            viewLoadIssues = opened.openResult.viewIssues
            selectedViewSpec = resolvePreferredView(from: opened.openResult.viewSpecs)
            vaultDiagnostics = (await opened.session.lastScanResult())?.diagnostics ?? []
            await refreshActiveView()
            await refreshUndoState()
            await refreshClipRecords()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    @discardableResult
    func createVault(
        name: String,
        primaryFolderURL: URL,
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        filterConfig: VaultFilterConfig = .inheritDefault,
        isICloudBacked: Bool = false,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async -> VaultDescriptor? {
        do {
            let created = try store.createVault(
                name: name,
                primaryFolderURL: primaryFolderURL,
                clipSubdirectory: clipSubdirectory,
                filterConfig: filterConfig,
                isICloudBacked: isICloudBacked
            )
            registeredVaults = store.allVaults()
            await openVault(created, store: store)
            return created
        } catch {
            presentError(error)
            return nil
        }
    }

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

    func switchVault(id: String, store: VaultRegistryStore = VaultRegistryStore()) async {
        guard let target = store.vault(id: id) else {
            presentError(VaultRegistryError.vaultNotFound(id))
            return
        }
        await openVault(target, store: store)
    }

    func renameVault(id: String, newName: String, store: VaultRegistryStore = VaultRegistryStore()) async {
        do {
            let updated = try store.renameVault(id: id, newName: newName)
            registeredVaults = store.allVaults()
            if activeVault?.id == id {
                activeVault = updated
                activeSpace = updated.toSpaceDescriptor()
            }
        } catch {
            presentError(error)
        }
    }

    func deleteVault(id: String, store: VaultRegistryStore = VaultRegistryStore()) async {
        let wasActive = activeVault?.id == id
        store.deleteVault(id: id)
        registeredVaults = store.allVaults()
        guard wasActive else { return }
        if let fallback = store.lastActiveVault() {
            await openVault(fallback, store: store)
        } else {
            Self.vaultScopeHolder.endAll()
            activeVault = nil
            vaultMountStates = [:]
            vaultClipRecords = []
            await ClipVaultService.shared.clearActiveVaultClipTarget()
            await closeActiveSpace()
        }
    }

    func addVaultMount(
        vaultID: String,
        folderURL: URL,
        name: String? = nil,
        isReadOnly: Bool = false,
        isICloudBacked: Bool = false,
        setAsPrimary: Bool = false,
        setAsClipTarget: Bool = false,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.addMount(
                vaultID: vaultID, folderURL: folderURL, name: name,
                isReadOnly: isReadOnly, isICloudBacked: isICloudBacked,
                setAsPrimary: setAsPrimary, setAsClipTarget: setAsClipTarget
            )
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID { await applyUpdatedActiveVault(updated, store: store) }
        } catch {
            presentError(error)
        }
    }

    func removeVaultMount(vaultID: String, mountID: String, store: VaultRegistryStore = VaultRegistryStore()) async {
        do {
            let updated = try store.removeMount(vaultID: vaultID, mountID: mountID)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID { await applyUpdatedActiveVault(updated, store: store) }
        } catch {
            presentError(error)
        }
    }

    func reauthorizeVaultMount(
        vaultID: String,
        mountID: String,
        folderURL: URL,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.reauthorizeMount(vaultID: vaultID, mountID: mountID, folderURL: folderURL)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID { await applyUpdatedActiveVault(updated, store: store) }
        } catch {
            presentError(error)
        }
    }

    func updateVaultFilterConfig(
        vaultID: String,
        filterConfig: VaultFilterConfig,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.updateFilterConfig(vaultID: vaultID, filterConfig: filterConfig)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID { await applyUpdatedActiveVault(updated, store: store) }
        } catch {
            presentError(error)
        }
    }

    func updateVaultClipSubdirectory(
        vaultID: String,
        subdirectory: String,
        store: VaultRegistryStore = VaultRegistryStore()
    ) async {
        do {
            let updated = try store.updateClipSubdirectory(vaultID: vaultID, subdirectory: subdirectory)
            registeredVaults = store.allVaults()
            if activeVault?.id == vaultID {
                activeVault = updated
                await syncClipServiceTarget(for: updated, store: store)
                await refreshClipRecords()
            }
        } catch {
            presentError(error)
        }
    }

    private func applyUpdatedActiveVault(_ vault: VaultDescriptor, store: VaultRegistryStore) async {
        activeVault = vault
        activeSpace = vault.toSpaceDescriptor()
        vaultMountStates = Self.vaultScopeHolder.syncAccess(for: vault, registry: store)
        await syncClipServiceTarget(for: vault, store: store)
        if let session = activeSession {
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
}
