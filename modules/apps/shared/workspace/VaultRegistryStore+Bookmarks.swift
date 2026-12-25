import FocalCore
import Foundation

/// Mount mutation, Security-Scoped Bookmark management, `.focal/vault.json` sync,
/// and first-upgrade legacy workspace + clip vault migration for `VaultRegistryStore`.
public extension VaultRegistryStore {
    func clipTargetMount(for vault: VaultDescriptor) -> VaultFolderMount? {
        let state = loadState()
        if let preferredID = state.clipTargetMountIDByVaultID[vault.id],
           let preferred = vault.mounts.first(where: { $0.id == preferredID && !$0.isReadOnly }) {
            return preferred
        }
        if let primary = vault.primaryMount, !primary.isReadOnly {
            return primary
        }
        return vault.mounts.first(where: { !$0.isReadOnly }) ?? vault.primaryMount
    }

    func clipTargetURL(for vault: VaultDescriptor) -> URL? {
        guard let mount = clipTargetMount(for: vault), !mount.path.isEmpty else { return nil }
        let root = URL(fileURLWithPath: mount.path, isDirectory: true)
        return root.appendingPathComponent(vault.clipSubdirectory, isDirectory: true)
    }

    @discardableResult
    func addMount(
        vaultID: String,
        folderURL: URL,
        name: String? = nil,
        isReadOnly: Bool = false,
        isICloudBacked: Bool = false,
        setAsPrimary: Bool = false,
        setAsClipTarget: Bool = false,
        saveBookmark: Bool = true,
        alreadyAccessing: Bool = false
    ) throws -> VaultDescriptor {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        let resolvedURL = folderURL.resolvingSymlinksInPath().standardizedFileURL
        let existing = state.vaults[idx]
        let label = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? resolvedURL.lastPathComponent
        let baseMountID = VaultDescriptor.sanitizedID(label.lowercased().replacingOccurrences(of: " ", with: "-"))
        let mountID = uniqueVaultID(base: baseMountID, existing: Set(existing.mounts.map(\.id)))
        let bKey = Self.bookmarkKey(vaultID: vaultID, mountID: mountID)
        let newMount = VaultFolderMount(
            id: mountID,
            name: label,
            path: resolvedURL.path,
            isPrimary: setAsPrimary,
            isReadOnly: isReadOnly,
            isICloudBacked: isICloudBacked,
            bookmarkKey: bKey
        )
        var mounts = setAsPrimary
            ? existing.mounts.map {
                VaultFolderMount(
                    id: $0.id, name: $0.name, path: $0.path, isPrimary: false,
                    isReadOnly: $0.isReadOnly, isICloudBacked: $0.isICloudBacked, bookmarkKey: $0.bookmarkKey
                )
            }
            : existing.mounts
        mounts.append(newMount)
        if saveBookmark {
            _ = try? saveMountBookmark(
                vaultID: vaultID, mountID: mountID, bookmarkKey: bKey,
                folderURL: resolvedURL, alreadyAccessing: alreadyAccessing
            )
        }
        let updated = rebuildVault(existing, mounts: mounts)
        state.vaults[idx] = updated
        if setAsClipTarget && !isReadOnly {
            state.clipTargetMountIDByVaultID[vaultID] = mountID
        }
        saveState(state)
        if setAsPrimary { try? syncSharedConfigToDisk(for: updated) }
        return updated
    }

    @discardableResult
    func removeMount(vaultID: String, mountID: String) throws -> VaultDescriptor {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        let existing = state.vaults[idx]
        guard existing.mounts.count > 1 else { throw VaultRegistryError.cannotRemoveLastMount(vaultID) }
        guard let removeIdx = existing.mounts.firstIndex(where: { $0.id == mountID }) else {
            throw VaultRegistryError.mountNotFound(vaultID: vaultID, mountID: mountID)
        }
        var mounts = existing.mounts
        let removed = mounts.remove(at: removeIdx)
        removeMountBookmark(vaultID: vaultID, mountID: mountID, bookmarkKey: removed.bookmarkKey)
        if removed.isPrimary, let first = mounts.first {
            mounts[0] = VaultFolderMount(
                id: first.id, name: first.name, path: first.path, isPrimary: true,
                isReadOnly: first.isReadOnly, isICloudBacked: first.isICloudBacked, bookmarkKey: first.bookmarkKey
            )
        }
        let updated = rebuildVault(existing, mounts: mounts)
        state.vaults[idx] = updated
        if state.clipTargetMountIDByVaultID[vaultID] == mountID {
            state.clipTargetMountIDByVaultID[vaultID] = mounts.first(where: { !$0.isReadOnly })?.id ?? mounts.first?.id
        }
        saveState(state)
        return updated
    }

    @discardableResult
    func updateClipSubdirectory(vaultID: String, subdirectory: String) throws -> VaultDescriptor {
        try mutateVault(id: vaultID) { v in
            VaultDescriptor(
                id: v.id, name: v.name, mounts: v.mounts,
                clipSubdirectory: subdirectory, syncBusPath: v.syncBusPath,
                filterConfig: v.filterConfig, isDefault: v.isDefault
            )
        }
    }

    @discardableResult
    func updateFilterConfig(vaultID: String, filterConfig: VaultFilterConfig) throws -> VaultDescriptor {
        try mutateVault(id: vaultID) { v in
            VaultDescriptor(
                id: v.id, name: v.name, mounts: v.mounts,
                clipSubdirectory: v.clipSubdirectory, syncBusPath: v.syncBusPath,
                filterConfig: filterConfig.normalized(), isDefault: v.isDefault
            )
        }
    }

    @discardableResult
    func setClipTargetMount(vaultID: String, mountID: String) throws -> VaultDescriptor {
        var state = loadState()
        guard let vault = state.vaults.first(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        guard vault.mounts.contains(where: { $0.id == mountID }) else {
            throw VaultRegistryError.mountNotFound(vaultID: vaultID, mountID: mountID)
        }
        state.clipTargetMountIDByVaultID[vaultID] = mountID
        saveState(state)
        return vault
    }

    @discardableResult
    func saveMountBookmark(
        vaultID: String,
        mountID: String,
        bookmarkKey: String? = nil,
        folderURL: URL,
        alreadyAccessing: Bool = false
    ) throws -> VaultMountBookmarkState {
        let accessed = alreadyAccessing ? false : folderURL.startAccessingSecurityScopedResource()
        defer { if accessed { folderURL.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let data: Data
        if let scoped = try? folderURL.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            data = scoped
        } else {
            data = try folderURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        #else
        let data = try folderURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
        let key = bookmarkKey ?? Self.bookmarkKey(vaultID: vaultID, mountID: mountID)
        defaults.set(data, forKey: key)
        return .authorized
    }

    func removeMountBookmark(vaultID: String, mountID: String, bookmarkKey: String?) {
        let key = bookmarkKey ?? Self.bookmarkKey(vaultID: vaultID, mountID: mountID)
        defaults.removeObject(forKey: key)
    }

    func resolveMount(vaultID: String, mount: VaultFolderMount) -> (url: URL?, state: VaultMountBookmarkState) {
        let key = mount.bookmarkKey ?? Self.bookmarkKey(vaultID: vaultID, mountID: mount.id)
        if let data = defaults.data(forKey: key) {
            var isStale = false
            #if os(macOS)
            var resolved = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale)
            if resolved == nil {
                isStale = false
                resolved = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
            }
            #else
            let resolved = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
            #endif
            guard let resolved else { return (nil, .needsReauthorization) }
            let exists = FileManager.default.fileExists(atPath: resolved.path)
            if isStale, (try? saveMountBookmark(vaultID: vaultID, mountID: mount.id, bookmarkKey: key, folderURL: resolved)) != nil {
                return (resolved, exists ? .staleRefreshed : .missingDirectory)
            }
            return (resolved, exists ? .authorized : .missingDirectory)
        }
        guard !mount.path.isEmpty else { return (nil, .missingBookmark) }
        let url = URL(fileURLWithPath: mount.path, isDirectory: true)
        return (url, FileManager.default.fileExists(atPath: url.path) ? .missingBookmark : .missingDirectory)
    }

    func mountBookmarkStates(for vault: VaultDescriptor) -> [String: VaultMountBookmarkState] {
        var states: [String: VaultMountBookmarkState] = [:]
        for mount in vault.mounts {
            states[mount.id] = resolveMount(vaultID: vault.id, mount: mount).state
        }
        return states
    }

    @discardableResult
    func reauthorizeMount(
        vaultID: String,
        mountID: String,
        folderURL: URL,
        alreadyAccessing: Bool = false
    ) throws -> VaultDescriptor {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == vaultID }) else {
            throw VaultRegistryError.vaultNotFound(vaultID)
        }
        let existing = state.vaults[idx]
        guard let mIdx = existing.mounts.firstIndex(where: { $0.id == mountID }) else {
            throw VaultRegistryError.mountNotFound(vaultID: vaultID, mountID: mountID)
        }
        let resolvedURL = folderURL.resolvingSymlinksInPath().standardizedFileURL
        let old = existing.mounts[mIdx]
        let bKey = old.bookmarkKey ?? Self.bookmarkKey(vaultID: vaultID, mountID: mountID)
        _ = try saveMountBookmark(vaultID: vaultID, mountID: mountID, bookmarkKey: bKey, folderURL: resolvedURL, alreadyAccessing: alreadyAccessing)
        var mounts = existing.mounts
        mounts[mIdx] = VaultFolderMount(
            id: old.id, name: old.name, path: resolvedURL.path, isPrimary: old.isPrimary,
            isReadOnly: old.isReadOnly, isICloudBacked: old.isICloudBacked, bookmarkKey: bKey
        )
        let updated = rebuildVault(existing, mounts: mounts)
        state.vaults[idx] = updated
        saveState(state)
        return updated
    }

    private func mutateVault(id: String, _ transform: (VaultDescriptor) -> VaultDescriptor) throws -> VaultDescriptor {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == id }) else {
            throw VaultRegistryError.vaultNotFound(id)
        }
        let updated = transform(state.vaults[idx])
        state.vaults[idx] = updated
        saveState(state)
        try? syncSharedConfigToDisk(for: updated)
        return updated
    }

    private func rebuildVault(_ v: VaultDescriptor, mounts: [VaultFolderMount]) -> VaultDescriptor {
        VaultDescriptor(
            id: v.id, name: v.name, mounts: mounts,
            clipSubdirectory: v.clipSubdirectory, syncBusPath: v.syncBusPath,
            filterConfig: v.filterConfig, isDefault: v.isDefault
        )
    }
}
