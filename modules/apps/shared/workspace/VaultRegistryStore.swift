import FocalCore
import Foundation

/// Persisted authorization state of a single `VaultFolderMount` Security-Scoped Bookmark.
public enum VaultMountBookmarkState: String, Codable, Equatable, Sendable {
    case authorized
    case staleRefreshed
    case needsReauthorization
    case missingBookmark
    case missingDirectory

    public var isUsable: Bool {
        switch self {
        case .authorized, .staleRefreshed:
            return true
        case .needsReauthorization, .missingBookmark, .missingDirectory:
            return false
        }
    }
}

/// Errors emitted by `VaultRegistryStore` CRUD and mount management operations.
public enum VaultRegistryError: Error, LocalizedError, Equatable, Sendable {
    case vaultNotFound(String)
    case mountNotFound(vaultID: String, mountID: String)
    case emptyName
    case cannotRemoveLastMount(String)
    case missingPrimaryMount(String)

    public var errorDescription: String? {
        switch self {
        case .vaultNotFound(let id): return "未找到 Vault：\(id)"
        case .mountNotFound(_, let mountID): return "未找到挂载目录：\(mountID)"
        case .emptyName: return "Vault 名称不能为空"
        case .cannotRemoveLastMount: return "至少保留一个挂载目录"
        case .missingPrimaryMount(let id): return "Vault 缺少主目录：\(id)"
        }
    }
}

/// Serializable registry state backing multi-vault switching and last-active recovery.
public struct VaultRegistryState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var vaults: [VaultDescriptor]
    public var lastActiveVaultID: String?
    public var clipTargetMountIDByVaultID: [String: String]
    public var globalFilterConfig: VaultFilterConfig
    public var didMigrateLegacy: Bool

    public init(
        schemaVersion: Int = VaultRegistryState.currentSchemaVersion,
        vaults: [VaultDescriptor] = [],
        lastActiveVaultID: String? = nil,
        clipTargetMountIDByVaultID: [String: String] = [:],
        globalFilterConfig: VaultFilterConfig = .defaultGlobal,
        didMigrateLegacy: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.vaults = vaults
        self.lastActiveVaultID = lastActiveVaultID
        self.clipTargetMountIDByVaultID = clipTargetMountIDByVaultID
        self.globalFilterConfig = globalFilterConfig
        self.didMigrateLegacy = didMigrateLegacy
    }
}

/// Persists multi-vault definitions, per-mount Security-Scoped Bookmarks, last-active vault ID,
/// global filter defaults, and isolated `Application Support/Focal/indexes/vault_<id>.sqlite` paths.
public struct VaultRegistryStore: Sendable {
    public static let registryKey = "focal.vault.registry.v1"
    public static let lastActiveVaultKey = "focal.vault.last_active_id.v1"

    let suiteName: String?
    let appSupportBaseURL: URL?

    public init(suiteName: String? = nil, appSupportBaseURL: URL? = nil) {
        self.suiteName = suiteName
        self.appSupportBaseURL = appSupportBaseURL
    }

    var defaults: UserDefaults {
        if let suiteName, let shared = UserDefaults(suiteName: suiteName) {
            return shared
        }
        return .standard
    }

    public static func resolvedAppSupportBase(override: URL? = nil) -> URL {
        override
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// Isolated local SQLite index path: `<AppSupport>/Focal/indexes/vault_<id>.sqlite`.
    public static func databaseURL(for vaultID: String, appSupportBaseURL: URL? = nil) -> URL {
        let safeID = VaultDescriptor.sanitizedID(vaultID)
        return resolvedAppSupportBase(override: appSupportBaseURL)
            .appendingPathComponent("Focal/indexes", isDirectory: true)
            .appendingPathComponent("vault_\(safeID).sqlite", isDirectory: false)
    }

    /// Isolated sync bus path: `<AppSupport>/Focal/sync-buses/<id>`.
    public static func syncBusURL(for vaultID: String, appSupportBaseURL: URL? = nil) -> URL {
        let safeID = VaultDescriptor.sanitizedID(vaultID)
        return resolvedAppSupportBase(override: appSupportBaseURL)
            .appendingPathComponent("Focal/sync-buses", isDirectory: true)
            .appendingPathComponent(safeID, isDirectory: true)
    }

    public static func bookmarkKey(vaultID: String, mountID: String) -> String {
        let safeVault = VaultDescriptor.sanitizedID(vaultID)
        let safeMount = VaultDescriptor.sanitizedID(mountID)
        return "focal.vault.bookmark.v1.\(safeVault).\(safeMount)"
    }

    public func databaseURL(for vaultID: String) -> URL {
        Self.databaseURL(for: vaultID, appSupportBaseURL: appSupportBaseURL)
    }

    public func loadState() -> VaultRegistryState {
        guard let data = defaults.data(forKey: Self.registryKey),
              let decoded = try? JSONDecoder().decode(VaultRegistryState.self, from: data) else {
            return VaultRegistryState()
        }
        return decoded
    }

    public func saveState(_ state: VaultRegistryState) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.registryKey)
        }
        if let lastID = state.lastActiveVaultID {
            defaults.set(lastID, forKey: Self.lastActiveVaultKey)
        } else {
            defaults.removeObject(forKey: Self.lastActiveVaultKey)
        }
    }

    public func allVaults() -> [VaultDescriptor] {
        loadState().vaults.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public func vault(id: String) -> VaultDescriptor? {
        loadState().vaults.first(where: { $0.id == id })
    }

    public func lastActiveVaultID() -> String? {
        loadState().lastActiveVaultID ?? defaults.string(forKey: Self.lastActiveVaultKey)
    }

    public func lastActiveVault() -> VaultDescriptor? {
        let state = loadState()
        if let id = state.lastActiveVaultID, let match = state.vaults.first(where: { $0.id == id }) {
            return match
        }
        return state.vaults.first(where: { $0.isDefault }) ?? state.vaults.first
    }

    public func setLastActiveVault(id: String?) {
        var state = loadState()
        state.lastActiveVaultID = id
        saveState(state)
    }

    public func globalFilterConfig() -> VaultFilterConfig {
        loadState().globalFilterConfig
    }

    public func setGlobalFilterConfig(_ config: VaultFilterConfig) {
        var state = loadState()
        state.globalFilterConfig = config.normalized()
        saveState(state)
    }

    @discardableResult
    public func createVault(
        name: String,
        primaryFolderURL: URL,
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        filterConfig: VaultFilterConfig = .inheritDefault,
        isICloudBacked: Bool = false,
        saveBookmark: Bool = true,
        alreadyAccessing: Bool = false
    ) throws -> VaultDescriptor {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw VaultRegistryError.emptyName }
        let resolvedURL = primaryFolderURL.resolvingSymlinksInPath().standardizedFileURL
        var state = loadState()
        let baseID = VaultDescriptor.sanitizedID(cleanName.lowercased().replacingOccurrences(of: " ", with: "-"))
        let vaultID = uniqueVaultID(base: baseID, existing: Set(state.vaults.map(\.id)))
        let mountID = "\(vaultID)-primary"
        let bKey = Self.bookmarkKey(vaultID: vaultID, mountID: mountID)
        let mount = VaultFolderMount(
            id: mountID, name: resolvedURL.lastPathComponent.isEmpty ? cleanName : resolvedURL.lastPathComponent,
            path: resolvedURL.path, isPrimary: true, isReadOnly: false, isICloudBacked: isICloudBacked, bookmarkKey: bKey
        )
        let vault = VaultDescriptor(
            id: vaultID, name: cleanName, mounts: [mount], clipSubdirectory: clipSubdirectory,
            syncBusPath: Self.syncBusURL(for: vaultID, appSupportBaseURL: appSupportBaseURL).path,
            filterConfig: filterConfig.normalized(), isDefault: state.vaults.isEmpty
        )
        if saveBookmark {
            _ = try? saveMountBookmark(vaultID: vaultID, mountID: mountID, bookmarkKey: bKey, folderURL: resolvedURL, alreadyAccessing: alreadyAccessing)
        }
        state.vaults.append(vault)
        state.clipTargetMountIDByVaultID[vaultID] = mountID
        state.lastActiveVaultID = vaultID
        saveState(state)
        try? syncSharedConfigToDisk(for: vault)
        return vault
    }

    public func upsertVault(_ vault: VaultDescriptor, clipTargetMountID: String? = nil) {
        var state = loadState()
        if let idx = state.vaults.firstIndex(where: { $0.id == vault.id }) {
            state.vaults[idx] = vault
        } else {
            state.vaults.append(vault)
        }
        if let clipTargetMountID {
            state.clipTargetMountIDByVaultID[vault.id] = clipTargetMountID
        }
        saveState(state)
    }

    @discardableResult
    public func renameVault(id: String, newName: String) throws -> VaultDescriptor {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw VaultRegistryError.emptyName }
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == id }) else {
            throw VaultRegistryError.vaultNotFound(id)
        }
        let existing = state.vaults[idx]
        let updated = VaultDescriptor(
            id: existing.id, name: clean, mounts: existing.mounts,
            clipSubdirectory: existing.clipSubdirectory, syncBusPath: existing.syncBusPath,
            filterConfig: existing.filterConfig, isDefault: existing.isDefault
        )
        state.vaults[idx] = updated
        saveState(state)
        try? syncSharedConfigToDisk(for: updated)
        return updated
    }

    public func deleteVault(id: String) {
        var state = loadState()
        guard let idx = state.vaults.firstIndex(where: { $0.id == id }) else { return }
        let removed = state.vaults.remove(at: idx)
        for mount in removed.mounts {
            removeMountBookmark(vaultID: id, mountID: mount.id, bookmarkKey: mount.bookmarkKey)
        }
        state.clipTargetMountIDByVaultID.removeValue(forKey: id)
        if state.lastActiveVaultID == id {
            state.lastActiveVaultID = state.vaults.first(where: { $0.isDefault })?.id ?? state.vaults.first?.id
        }
        saveState(state)
    }

    func uniqueVaultID(base: String, existing: Set<String>) -> String {
        let seed = base.isEmpty ? "vault" : base
        if !existing.contains(seed) { return seed }
        var suffix = 2
        while existing.contains("\(seed)-\(suffix)") { suffix += 1 }
        return "\(seed)-\(suffix)"
    }
}
