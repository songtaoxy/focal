import Foundation

/// Record classification admitted by Focal v3.0 explicit frontmatter (`task: Y` / `clip: Y`).
public enum FocalRecordKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case task
    case clip
}

/// A single local or iCloud folder mount belonging to a unified `VaultDescriptor`.
public struct VaultFolderMount: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let name: String
    public let path: String
    public let isPrimary: Bool
    public let isReadOnly: Bool
    public let isICloudBacked: Bool
    public let bookmarkKey: String?

    public init(
        id: String,
        name: String,
        path: String,
        isPrimary: Bool = false,
        isReadOnly: Bool = false,
        isICloudBacked: Bool = false,
        bookmarkKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isPrimary = isPrimary
        self.isReadOnly = isReadOnly
        self.isICloudBacked = isICloudBacked
        self.bookmarkKey = bookmarkKey
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, isPrimary, isReadOnly, isICloudBacked, bookmarkKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? self.id
        self.path = (try c.decode(String.self, forKey: .path)).trimmingCharacters(in: .whitespacesAndNewlines)
        self.isPrimary = try c.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        self.isReadOnly = try c.decodeIfPresent(Bool.self, forKey: .isReadOnly) ?? false
        self.isICloudBacked = try c.decodeIfPresent(Bool.self, forKey: .isICloudBacked) ?? false
        self.bookmarkKey = try c.decodeIfPresent(String.self, forKey: .bookmarkKey)
    }
}

/// Unified Vault descriptor supporting `1..N` mounted folders, clip storage, and filter rules.
public struct VaultDescriptor: Sendable, Equatable, Hashable, Codable, Identifiable {
    public static let defaultClipSubdirectory = "clips"
    public static let sharedConfigRelativePath = ".focal/vault.json"

    public let id: String
    public let name: String
    public let mounts: [VaultFolderMount]
    public let clipSubdirectory: String
    public let syncBusPath: String?
    public let filterConfig: VaultFilterConfig
    public let isDefault: Bool

    public init(
        id: String,
        name: String,
        mounts: [VaultFolderMount],
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        syncBusPath: String? = nil,
        filterConfig: VaultFilterConfig = .inheritDefault,
        isDefault: Bool = false
    ) {
        self.id = id
        self.name = name
        self.mounts = mounts
        self.clipSubdirectory = Self.normalizeSubdirectory(clipSubdirectory)
        self.syncBusPath = syncBusPath
        self.filterConfig = filterConfig
        self.isDefault = isDefault
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, mounts, clipSubdirectory, syncBusPath, filterConfig, isDefault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.mounts = try c.decodeIfPresent([VaultFolderMount].self, forKey: .mounts) ?? []
        let rawClip = try c.decodeIfPresent(String.self, forKey: .clipSubdirectory) ?? Self.defaultClipSubdirectory
        self.clipSubdirectory = Self.normalizeSubdirectory(rawClip)
        self.syncBusPath = try c.decodeIfPresent(String.self, forKey: .syncBusPath)
        self.filterConfig = try c.decodeIfPresent(VaultFilterConfig.self, forKey: .filterConfig) ?? .inheritDefault
        self.isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }

    public var primaryMount: VaultFolderMount? {
        mounts.first(where: { $0.isPrimary }) ?? mounts.first
    }

    public var primaryRootPath: String {
        primaryMount?.path ?? ""
    }

    public var databaseFileName: String {
        "vault_\(Self.sanitizedID(id)).sqlite"
    }

    public func toSpaceDescriptor() -> SpaceDescriptor {
        SpaceDescriptor(
            id: id,
            name: name,
            repoPath: primaryRootPath,
            syncBusPath: syncBusPath ?? "",
            isDefault: isDefault
        )
    }

    public static func from(
        space: SpaceDescriptor,
        clipSubdirectory: String = defaultClipSubdirectory,
        filterConfig: VaultFilterConfig = .inheritDefault
    ) -> VaultDescriptor {
        let mount = VaultFolderMount(
            id: "\(sanitizedID(space.id))-primary",
            name: space.name,
            path: space.repoPath,
            isPrimary: true
        )
        return VaultDescriptor(
            id: space.id,
            name: space.name,
            mounts: space.repoPath.isEmpty ? [] : [mount],
            clipSubdirectory: clipSubdirectory,
            syncBusPath: space.syncBusPath.isEmpty ? nil : space.syncBusPath,
            filterConfig: filterConfig,
            isDefault: space.isDefault
        )
    }

    public static func normalizeSubdirectory(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while value.hasPrefix("/") { value.removeFirst() }
        while value.hasSuffix("/") { value.removeLast() }
        return value.isEmpty ? defaultClipSubdirectory : value
    }

    public static func sanitizedID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isAlphaNum = (48...57).contains(v) || (65...90).contains(v) || (97...122).contains(v)
            if isAlphaNum || scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "_"
        }
        let result = String(allowed)
        return result.isEmpty ? "default" : result
    }
}

/// Cross-device vault metadata persisted at `<primaryMount>/.focal/vault.json`.
public struct VaultSharedConfig: Sendable, Equatable, Hashable, Codable {
    public static let schemaVersionCurrent = 1
    public static let relativePath = VaultDescriptor.sharedConfigRelativePath

    public let schemaVersion: Int
    public let vaultID: String
    public let name: String
    public let clipSubdirectory: String
    public let filter: VaultFilterConfig
    public let updatedAtISO8601: String?

    public init(
        schemaVersion: Int = VaultSharedConfig.schemaVersionCurrent,
        vaultID: String,
        name: String,
        clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory,
        filter: VaultFilterConfig = .inheritDefault,
        updatedAtISO8601: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.vaultID = vaultID
        self.name = name
        self.clipSubdirectory = VaultDescriptor.normalizeSubdirectory(clipSubdirectory)
        self.filter = filter
        self.updatedAtISO8601 = updatedAtISO8601
    }

    public init(descriptor: VaultDescriptor, updatedAtISO8601: String? = nil) {
        self.init(
            schemaVersion: Self.schemaVersionCurrent,
            vaultID: descriptor.id,
            name: descriptor.name,
            clipSubdirectory: descriptor.clipSubdirectory,
            filter: descriptor.filterConfig.normalized(),
            updatedAtISO8601: updatedAtISO8601
        )
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, vaultID, name, clipSubdirectory, filter, updatedAtISO8601
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersionCurrent
        self.vaultID = try c.decode(String.self, forKey: .vaultID)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? self.vaultID
        let rawClip = try c.decodeIfPresent(String.self, forKey: .clipSubdirectory) ?? VaultDescriptor.defaultClipSubdirectory
        self.clipSubdirectory = VaultDescriptor.normalizeSubdirectory(rawClip)
        self.filter = try c.decodeIfPresent(VaultFilterConfig.self, forKey: .filter) ?? .inheritDefault
        self.updatedAtISO8601 = try c.decodeIfPresent(String.self, forKey: .updatedAtISO8601)
    }

    public func applying(to descriptor: VaultDescriptor) -> VaultDescriptor {
        VaultDescriptor(
            id: descriptor.id,
            name: name.isEmpty ? descriptor.name : name,
            mounts: descriptor.mounts,
            clipSubdirectory: clipSubdirectory,
            syncBusPath: descriptor.syncBusPath,
            filterConfig: filter.normalized(),
            isDefault: descriptor.isDefault
        )
    }
}
