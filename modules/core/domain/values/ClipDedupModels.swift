import Foundation

/// 10-field canonical deduplication input matching `desktop-clip-md` / `web-clip-md`.
public struct ClipFingerprintInput: Codable, Equatable, Sendable {
    public var sourceUrl: String
    public var excerpt: String
    public var includeContext: Bool
    public var context: String
    public var thought: String
    public var title: String
    public var slug: String
    public var tags: String
    public var dirMode: String
    public var quoteExcerpt: Bool

    public init(
        sourceUrl: String = "",
        excerpt: String,
        includeContext: Bool = true,
        context: String = "",
        thought: String = "",
        title: String = "",
        slug: String = "",
        tags: String = "",
        dirMode: String = ClipDirectoryMode.flat.rawValue,
        quoteExcerpt: Bool = false
    ) {
        self.sourceUrl = sourceUrl
        self.excerpt = excerpt
        self.includeContext = includeContext
        self.context = context
        self.thought = thought
        self.title = title
        self.slug = slug
        self.tags = tags
        self.dirMode = dirMode
        self.quoteExcerpt = quoteExcerpt
    }
}

public enum ClipDuplicateMatchKind: String, Codable, Equatable, Sendable {
    case fingerprint
    case contentHash
    case directoryScan

    public var reasonDescription: String {
        switch self {
        case .fingerprint:
            return "检测到重复摘录（与历史 10 字段指纹一致）"
        case .contentHash:
            return "检测到重复摘录（与历史归一化正文 SHA-256 一致）"
        case .directoryScan:
            return "检测到重复摘录（iCloud 目录已有相同正文 .md）"
        }
    }
}

public struct ClipDedupEntry: Codable, Equatable, Sendable {
    public var fingerprint: String
    public var savedAtIso: String
    public var relativePath: String
    public var fullPath: String
    public var title: String
    public var contentHash: String?

    public init(
        fingerprint: String,
        savedAtIso: String,
        relativePath: String,
        fullPath: String,
        title: String,
        contentHash: String? = nil
    ) {
        self.fingerprint = fingerprint
        self.savedAtIso = savedAtIso
        self.relativePath = relativePath
        self.fullPath = fullPath
        self.title = title
        self.contentHash = contentHash
    }
}

public struct ClipDuplicateMatch: Equatable, Sendable {
    public let entry: ClipDedupEntry
    public let kind: ClipDuplicateMatchKind

    public init(entry: ClipDedupEntry, kind: ClipDuplicateMatchKind) {
        self.entry = entry
        self.kind = kind
    }
}

public struct ClipSaveOutcome: Equatable, Sendable {
    public let finalFilename: String
    public let relativePath: String
    public let fullPath: String
    public let title: String
    public let fingerprint: String
    public let contentHash: String
    public let savedAtIso: String
    public let isICloudBacked: Bool

    public init(
        finalFilename: String,
        relativePath: String,
        fullPath: String,
        title: String,
        fingerprint: String,
        contentHash: String,
        savedAtIso: String,
        isICloudBacked: Bool
    ) {
        self.finalFilename = finalFilename
        self.relativePath = relativePath
        self.fullPath = fullPath
        self.title = title
        self.fingerprint = fingerprint
        self.contentHash = contentHash
        self.savedAtIso = savedAtIso
        self.isICloudBacked = isICloudBacked
    }
}
