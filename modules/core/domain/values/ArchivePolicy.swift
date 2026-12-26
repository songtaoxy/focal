import Foundation

/// Validation errors for `ArchivePolicy` matching `ais/schemas/archive-policy.schema.json`.
public enum ArchivePolicyError: Error, Sendable, Equatable {
    case unsupportedSchemaVersion(Int)
    case negativeRetentionDays(Int)
    case invalidArchiveDirectory(String)
    case emptyExcludedTag
}

/// Headless cold-archiving policy for completed and canceled Focal tasks.
public struct ArchivePolicy: Sendable, Equatable, Hashable, Codable {
    public static let defaultSchemaVersion = 1
    public static let defaultRetentionDays = 14
    public static let defaultArchiveDir = "archive"
    public static let `default` = ArchivePolicy()

    public let schemaVersion: Int
    public let retentionDays: Int
    public let archiveDir: String
    public let excludedTags: [String]
    public let includePrivate: Bool

    private let normalizedExcludedTags: Set<String>

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case retentionDays
        case archiveDir
        case excludedTags
        case includePrivate
    }

    public init(
        schemaVersion: Int = ArchivePolicy.defaultSchemaVersion,
        retentionDays: Int = ArchivePolicy.defaultRetentionDays,
        archiveDir: String = ArchivePolicy.defaultArchiveDir,
        excludedTags: [String] = [],
        includePrivate: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.retentionDays = retentionDays
        self.archiveDir = archiveDir
        let deduped = Self.dedupeSortedTags(excludedTags)
        self.excludedTags = deduped
        self.includePrivate = includePrivate
        self.normalizedExcludedTags = Set(deduped.map(Self.normalizeTag))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .schemaVersion)
        let retention = try c.decode(Int.self, forKey: .retentionDays)
        let dir = try c.decode(String.self, forKey: .archiveDir)
        let tags = try c.decode([String].self, forKey: .excludedTags)
        let includePriv = try c.decode(Bool.self, forKey: .includePrivate)
        self.init(
            schemaVersion: version,
            retentionDays: retention,
            archiveDir: dir,
            excludedTags: tags,
            includePrivate: includePriv
        )
        try validate()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(retentionDays, forKey: .retentionDays)
        try c.encode(archiveDir, forKey: .archiveDir)
        try c.encode(excludedTags, forKey: .excludedTags)
        try c.encode(includePrivate, forKey: .includePrivate)
    }

    /// Validates contract constraints matching `archive-policy.schema.json`.
    public func validate() throws {
        guard schemaVersion == Self.defaultSchemaVersion else {
            throw ArchivePolicyError.unsupportedSchemaVersion(schemaVersion)
        }
        guard retentionDays >= 0 else {
            throw ArchivePolicyError.negativeRetentionDays(retentionDays)
        }
        guard (try? AtomicFileWriter.validateRelativePath(archiveDir)) != nil else {
            throw ArchivePolicyError.invalidArchiveDirectory(archiveDir)
        }
        for tag in excludedTags where tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ArchivePolicyError.emptyExcludedTag
        }
    }

    /// Returns `true` when `task` meets status, privacy, tag, and calendar age eligibility.
    public func isEligible(_ task: TaskNode, referenceDate: FocalCalendarDate) -> Bool {
        guard task.status == .done || task.status == .canceled else {
            return false
        }
        if !includePrivate && task.meta.requiresPrivacyCircuitBreaker {
            return false
        }
        if !normalizedExcludedTags.isEmpty {
            for tag in task.meta.tags {
                if normalizedExcludedTags.contains(Self.normalizeTag(tag)) {
                    return false
                }
            }
        }
        guard let doneDate = completionDate(for: task) else {
            return false
        }
        return doneDate.daysUntil(referenceDate) >= retentionDays
    }

    /// Extracts the `FocalCalendarDate` from `task.meta.done` (`YYYY-MM-DD` or `YYYY-MM-DDTHH:MM`).
    public func completionDate(for task: TaskNode) -> FocalCalendarDate? {
        guard let rawDone = task.meta.done else { return nil }
        return FocalCalendarDate.splitDateAndSuffix(rawDone)?.date
    }

    /// Returns the relative archive file path (`<archiveDir>/YYYY-MM.md`) for a completion date.
    public func archiveRelativePath(for doneDate: FocalCalendarDate) -> String {
        "\(archiveDir)/\(doneDate.monthKey).md"
    }

    /// Decodes and validates a JSON-encoded `ArchivePolicy`.
    public static func decodeJSON(_ data: Data) throws -> ArchivePolicy {
        try JSONDecoder().decode(ArchivePolicy.self, from: data)
    }

    /// Encodes the policy deterministically with sorted keys.
    public func encodeJSON() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    private static func normalizeTag(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("@") || s.hasPrefix("#") {
            s.removeFirst()
        }
        return s
    }

    private static func dedupeSortedTags(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                result.append(trimmed)
                continue
            }
            let key = normalizeTag(trimmed)
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result.sorted()
    }
}
