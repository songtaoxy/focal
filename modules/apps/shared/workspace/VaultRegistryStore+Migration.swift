import FocalCore
import Foundation

/// Cross-device `.focal/vault.json` sync, first-upgrade legacy migration, and multi-mount security scopes.
public extension VaultRegistryStore {
    func sharedConfigURL(for vault: VaultDescriptor) -> URL? {
        guard let primary = vault.primaryMount, !primary.path.isEmpty else { return nil }
        return URL(fileURLWithPath: primary.path, isDirectory: true)
            .appendingPathComponent(VaultSharedConfig.relativePath)
    }

    func syncSharedConfigToDisk(for vault: VaultDescriptor) throws {
        guard let configURL = sharedConfigURL(for: vault),
              let primary = vault.primaryMount, !primary.isReadOnly else {
            return
        }
        let iso = ISO8601DateFormatter().string(from: Date())
        let payload = VaultSharedConfig(descriptor: vault, updatedAtISO8601: iso)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try FileManager.default.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try AtomicFileWriter.write(data, to: configURL)
    }

    func loadSharedConfigFromDisk(for vault: VaultDescriptor) -> VaultSharedConfig? {
        guard let configURL = sharedConfigURL(for: vault),
              let data = try? Data(contentsOf: configURL) else {
            return nil
        }
        return try? JSONDecoder().decode(VaultSharedConfig.self, from: data)
    }

    /// Reconciles local registry entry with `<primaryMount>/.focal/vault.json` if present.
    @discardableResult
    func reconcileSharedConfig(for vault: VaultDescriptor) -> VaultDescriptor {
        guard let shared = loadSharedConfigFromDisk(for: vault) else {
            try? syncSharedConfigToDisk(for: vault)
            return vault
        }
        let merged = shared.applying(to: vault)
        if merged != vault {
            upsertVault(merged)
        }
        return merged
    }

    /// One-time automatic upgrade merging legacy main workspace + legacy custom clip folder into a default Vault.
    @discardableResult
    func migrateLegacyIfNeeded(
        workspaceStore: WorkspaceBookmarkStore = WorkspaceBookmarkStore(),
        clipResolver: ClipVaultLocationResolver = ClipVaultLocationResolver()
    ) -> VaultDescriptor? {
        var state = loadState()
        guard !state.didMigrateLegacy else { return nil }
        guard state.vaults.isEmpty else {
            state.didMigrateLegacy = true
            saveState(state)
            return nil
        }

        let legacyWorkspace = workspaceStore.resolveSavedWorkspace()
        let hasLegacyClip = clipResolver.hasCustomFolderBinding
        let legacyClipLoc = hasLegacyClip ? clipResolver.resolve() : nil
        guard legacyWorkspace != nil || legacyClipLoc != nil else {
            return nil
        }

        var mounts: [VaultFolderMount] = []
        var vaultID = "default"
        var vaultName = "默认 Vault"
        var clipTargetMountID: String?

        if let ws = legacyWorkspace {
            let wsURL = ws.url.resolvingSymlinksInPath().standardizedFileURL
            vaultID = VaultDescriptor.sanitizedID(ws.descriptor.id)
            vaultName = ws.descriptor.name
            let mID = "\(vaultID)-primary"
            let bKey = Self.bookmarkKey(vaultID: vaultID, mountID: mID)
            _ = try? saveMountBookmark(vaultID: vaultID, mountID: mID, bookmarkKey: bKey, folderURL: wsURL)
            mounts.append(VaultFolderMount(
                id: mID, name: ws.descriptor.name, path: wsURL.path,
                isPrimary: true, isReadOnly: false, isICloudBacked: false, bookmarkKey: bKey
            ))
            clipTargetMountID = mID
        }

        if let clip = legacyClipLoc {
            let clipURL = clip.rootURL.resolvingSymlinksInPath().standardizedFileURL
            let alreadyMounted = mounts.contains {
                URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().standardizedFileURL.path == clipURL.path
            }
            if !alreadyMounted {
                let isPrimary = mounts.isEmpty
                let mID = isPrimary ? "default-primary" : "legacy-clips"
                let bKey = Self.bookmarkKey(vaultID: vaultID, mountID: mID)
                _ = try? saveMountBookmark(vaultID: vaultID, mountID: mID, bookmarkKey: bKey, folderURL: clipURL)
                mounts.append(VaultFolderMount(
                    id: mID, name: isPrimary ? vaultName : "剪藏", path: clipURL.path,
                    isPrimary: isPrimary, isReadOnly: false,
                    isICloudBacked: clip.kind.isICloudBacked, bookmarkKey: bKey
                ))
                clipTargetMountID = mID
            }
        }

        let mergedVault = VaultDescriptor(
            id: vaultID,
            name: vaultName,
            mounts: mounts,
            clipSubdirectory: VaultDescriptor.defaultClipSubdirectory,
            syncBusPath: Self.syncBusURL(for: vaultID, appSupportBaseURL: appSupportBaseURL).path,
            filterConfig: .inheritDefault,
            isDefault: true
        )
        state.vaults = [mergedVault]
        state.lastActiveVaultID = mergedVault.id
        if let clipTargetMountID {
            state.clipTargetMountIDByVaultID[mergedVault.id] = clipTargetMountID
        }
        state.didMigrateLegacy = true
        saveState(state)
        try? syncSharedConfigToDisk(for: mergedVault)
        return mergedVault
    }
}

/// Retains active security-scoped URLs across `1..N` mounts of the active Vault with balanced stop calls.
@MainActor
public final class VaultSecurityScopeHolder {
    private var activeURLs: [String: URL] = [:]

    public init() {}

    @discardableResult
    public func beginAccess(key: String, url: URL) -> Bool {
        if let existing = activeURLs[key], existing.standardizedFileURL == url.standardizedFileURL {
            return true
        }
        endAccess(key: key)
        if url.startAccessingSecurityScopedResource() {
            activeURLs[key] = url
            return true
        }
        return false
    }

    public func syncAccess(for vault: VaultDescriptor, registry: VaultRegistryStore) -> [String: VaultMountBookmarkState] {
        var states: [String: VaultMountBookmarkState] = [:]
        var keepKeys = Set<String>()
        for mount in vault.mounts {
            let scopeKey = "\(vault.id)::\(mount.id)"
            keepKeys.insert(scopeKey)
            let resolved = registry.resolveMount(vaultID: vault.id, mount: mount)
            states[mount.id] = resolved.state
            if let url = resolved.url, resolved.state.isUsable {
                _ = beginAccess(key: scopeKey, url: url)
            }
        }
        for existingKey in Array(activeURLs.keys) where !keepKeys.contains(existingKey) {
            endAccess(key: existingKey)
        }
        return states
    }

    public func endAccess(key: String) {
        if let url = activeURLs.removeValue(forKey: key) {
            url.stopAccessingSecurityScopedResource()
        }
    }

    public func endAll() {
        for url in activeURLs.values {
            url.stopAccessingSecurityScopedResource()
        }
        activeURLs.removeAll()
    }
}
