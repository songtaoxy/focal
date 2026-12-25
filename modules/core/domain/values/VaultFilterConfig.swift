import Foundation

/// Three-level vault filter policy controlling how a vault combines with global defaults.
public enum VaultFilterMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case inherit
    case extend
    case override
}

/// Deterministic directory and file exclusion rules with FNV-1a 64-bit change signature.
public struct VaultFilterConfig: Sendable, Equatable, Hashable, Codable {
    public let mode: VaultFilterMode
    public let skipHiddenItems: Bool
    public let ignoredDirectories: [String]
    public let ignoredFiles: [String]
    public let directoryRegexPatterns: [String]
    public let fileRegexPatterns: [String]

    public init(
        mode: VaultFilterMode = .inherit,
        skipHiddenItems: Bool = true,
        ignoredDirectories: [String] = [],
        ignoredFiles: [String] = [],
        directoryRegexPatterns: [String] = [],
        fileRegexPatterns: [String] = []
    ) {
        self.mode = mode
        self.skipHiddenItems = skipHiddenItems
        self.ignoredDirectories = ignoredDirectories
        self.ignoredFiles = ignoredFiles
        self.directoryRegexPatterns = directoryRegexPatterns
        self.fileRegexPatterns = fileRegexPatterns
    }

    public static let inheritDefault = VaultFilterConfig(
        mode: .inherit,
        skipHiddenItems: true
    )

    public static let defaultGlobal = VaultFilterConfig(
        mode: .override,
        skipHiddenItems: true,
        ignoredDirectories: [
            ".build",
            ".focal",
            ".git",
            ".obsidian",
            ".trash",
            ".worktrees",
            "DerivedData",
            "node_modules",
        ],
        ignoredFiles: [
            ".DS_Store",
            "Thumbs.db",
            "desktop.ini",
        ],
        directoryRegexPatterns: [],
        fileRegexPatterns: []
    )

    private enum CodingKeys: String, CodingKey {
        case mode
        case skipHiddenItems
        case ignoredDirectories
        case ignoredFiles
        case directoryRegexPatterns
        case fileRegexPatterns
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = try container.decodeIfPresent(VaultFilterMode.self, forKey: .mode) ?? .inherit
        self.skipHiddenItems = try container.decodeIfPresent(Bool.self, forKey: .skipHiddenItems) ?? true
        self.ignoredDirectories = try container.decodeIfPresent([String].self, forKey: .ignoredDirectories) ?? []
        self.ignoredFiles = try container.decodeIfPresent([String].self, forKey: .ignoredFiles) ?? []
        self.directoryRegexPatterns = try container.decodeIfPresent([String].self, forKey: .directoryRegexPatterns) ?? []
        self.fileRegexPatterns = try container.decodeIfPresent([String].self, forKey: .fileRegexPatterns) ?? []
    }

    /// Returns a canonically trimmed, deduplicated, and sorted copy for stable matching and hashing.
    public func normalized() -> VaultFilterConfig {
        VaultFilterConfig(
            mode: mode,
            skipHiddenItems: skipHiddenItems,
            ignoredDirectories: Self.normalizeEntries(ignoredDirectories, stripSlashes: true),
            ignoredFiles: Self.normalizeEntries(ignoredFiles, stripSlashes: true),
            directoryRegexPatterns: Self.normalizeEntries(directoryRegexPatterns, stripSlashes: false),
            fileRegexPatterns: Self.normalizeEntries(fileRegexPatterns, stripSlashes: false)
        )
    }

    /// Resolves this vault-level policy against the global default configuration.
    public func resolved(against global: VaultFilterConfig = .defaultGlobal) -> VaultFilterConfig {
        let normGlobal = global.normalized()
        let normSelf = self.normalized()
        switch normSelf.mode {
        case .inherit:
            return VaultFilterConfig(
                mode: .inherit,
                skipHiddenItems: normGlobal.skipHiddenItems,
                ignoredDirectories: normGlobal.ignoredDirectories,
                ignoredFiles: normGlobal.ignoredFiles,
                directoryRegexPatterns: normGlobal.directoryRegexPatterns,
                fileRegexPatterns: normGlobal.fileRegexPatterns
            )
        case .extend:
            return VaultFilterConfig(
                mode: .extend,
                skipHiddenItems: normSelf.skipHiddenItems,
                ignoredDirectories: Self.mergeSorted(normGlobal.ignoredDirectories, normSelf.ignoredDirectories),
                ignoredFiles: Self.mergeSorted(normGlobal.ignoredFiles, normSelf.ignoredFiles),
                directoryRegexPatterns: Self.mergeSorted(normGlobal.directoryRegexPatterns, normSelf.directoryRegexPatterns),
                fileRegexPatterns: Self.mergeSorted(normGlobal.fileRegexPatterns, normSelf.fileRegexPatterns)
            )
        case .override:
            return normSelf
        }
    }

    /// Deterministic FNV-1a 64-bit hex signature (16 lowercase hex chars) over normalized fields.
    public var signature: String {
        String(format: "%016llx", signatureValue)
    }

    /// Raw 64-bit FNV-1a hash value computed over normalized fields.
    public var signatureValue: UInt64 {
        let norm = normalized()
        var parts: [String] = [
            "v1",
            "m:\(norm.mode.rawValue)",
            "h:\(norm.skipHiddenItems ? "1" : "0")",
        ]
        appendSection("d", norm.ignoredDirectories, to: &parts)
        appendSection("f", norm.ignoredFiles, to: &parts)
        appendSection("dr", norm.directoryRegexPatterns, to: &parts)
        appendSection("fr", norm.fileRegexPatterns, to: &parts)
        let payload = parts.joined(separator: "\u{001E}")
        return Self.fnv1a64(payload)
    }

    private func appendSection(_ tag: String, _ values: [String], to parts: inout [String]) {
        parts.append("\(tag)#\(values.count)")
        for value in values {
            parts.append("\(value.utf8.count):\(value)")
        }
    }

    private static func normalizeEntries(_ raw: [String], stripSlashes: Bool) -> [String] {
        var unique = Set<String>()
        for entry in raw {
            var item = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            if stripSlashes {
                item = item.replacingOccurrences(of: "\\", with: "/")
                while item.hasPrefix("./") { item.removeFirst(2) }
                while item.hasPrefix("/") { item.removeFirst() }
                while item.hasSuffix("/") { item.removeLast() }
            }
            if !item.isEmpty {
                unique.insert(item)
            }
        }
        return unique.sorted()
    }

    private static func mergeSorted(_ lhs: [String], _ rhs: [String]) -> [String] {
        Array(Set(lhs).union(rhs)).sorted()
    }

    /// Standard FNV-1a 64-bit hash over UTF-8 bytes.
    public static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x00000100000001b3
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return hash
    }
}
