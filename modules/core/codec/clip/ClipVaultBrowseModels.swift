import Foundation

/// Filter mode for browsing clipped Markdown items inside the iCloud Clip Vault.
public enum ClipArchiveFilter: String, CaseIterable, Identifiable, Sendable {
    case pending
    case archived
    case all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pending: return "待分拣"
        case .archived: return "已归档"
        case .all: return "全部"
        }
    }
}

/// Parsed representation of a single `.md` clip discovered in the iCloud Clip Vault.
public struct ClipVaultItem: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }

    public let relativePath: String
    public let fullPath: String
    public let filename: String
    public let isArchived: Bool
    public let title: String
    public let createdAt: Date?
    public let createdAtIso: String
    public let modifiedAt: Date
    public let sourceUrl: String
    public let sourceTitle: String
    public let site: String
    public let selectionType: ClipSelectionType?
    public let hasThought: Bool
    public let tags: [String]
    public let sourceType: String
    public let sourceApp: String
    public let sourceBundleId: String
    public let excerptMarkdown: String
    public let contextMarkdown: String
    public let thoughtMarkdown: String
    public let rawBodyMarkdown: String
    public let isStructuredClip: Bool

    public init(
        relativePath: String,
        fullPath: String,
        filename: String,
        isArchived: Bool,
        title: String,
        createdAt: Date?,
        createdAtIso: String,
        modifiedAt: Date,
        sourceUrl: String,
        sourceTitle: String,
        site: String,
        selectionType: ClipSelectionType?,
        hasThought: Bool,
        tags: [String],
        sourceType: String,
        sourceApp: String,
        sourceBundleId: String,
        excerptMarkdown: String,
        contextMarkdown: String,
        thoughtMarkdown: String,
        rawBodyMarkdown: String,
        isStructuredClip: Bool
    ) {
        self.relativePath = relativePath
        self.fullPath = fullPath
        self.filename = filename
        self.isArchived = isArchived
        self.title = title
        self.createdAt = createdAt
        self.createdAtIso = createdAtIso
        self.modifiedAt = modifiedAt
        self.sourceUrl = sourceUrl
        self.sourceTitle = sourceTitle
        self.site = site
        self.selectionType = selectionType
        self.hasThought = hasThought
        self.tags = tags
        self.sourceType = sourceType
        self.sourceApp = sourceApp
        self.sourceBundleId = sourceBundleId
        self.excerptMarkdown = excerptMarkdown
        self.contextMarkdown = contextMarkdown
        self.thoughtMarkdown = thoughtMarkdown
        self.rawBodyMarkdown = rawBodyMarkdown
        self.isStructuredClip = isStructuredClip
    }

    public var sortDate: Date {
        createdAt ?? modifiedAt
    }

    public var sourceLabel: String {
        if !sourceApp.isEmpty { return sourceApp }
        if !sourceTitle.isEmpty && sourceTitle != title { return sourceTitle }
        if !site.isEmpty { return site }
        if let host = URL(string: sourceUrl)?.host, !host.isEmpty { return host }
        return sourceType.isEmpty ? "Markdown" : sourceType
    }

    public var previewSnippet: String {
        let base = excerptMarkdown.isEmpty ? rawBodyMarkdown : excerptMarkdown
        let collapsed = base
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        if collapsed.count <= 120 { return collapsed }
        return "\(collapsed.prefix(120))…"
    }

    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let needle = trimmed.lowercased()
        return title.lowercased().contains(needle)
            || excerptMarkdown.lowercased().contains(needle)
            || thoughtMarkdown.lowercased().contains(needle)
            || sourceTitle.lowercased().contains(needle)
            || sourceApp.lowercased().contains(needle)
            || sourceUrl.lowercased().contains(needle)
            || site.lowercased().contains(needle)
            || relativePath.lowercased().contains(needle)
            || tags.contains(where: { $0.lowercased().contains(needle) })
    }
}

/// Aggregated snapshot of clips scanned from a vault root directory.
public struct ClipVaultSnapshot: Equatable, Sendable {
    public let rootPath: String
    public let items: [ClipVaultItem]
    public let pendingCount: Int
    public let archivedCount: Int
    public let scannedAt: Date

    public init(
        rootPath: String,
        items: [ClipVaultItem],
        pendingCount: Int,
        archivedCount: Int,
        scannedAt: Date = Date()
    ) {
        self.rootPath = rootPath
        self.items = items
        self.pendingCount = pendingCount
        self.archivedCount = archivedCount
        self.scannedAt = scannedAt
    }

    public static func empty(rootPath: String = "") -> ClipVaultSnapshot {
        ClipVaultSnapshot(rootPath: rootPath, items: [], pendingCount: 0, archivedCount: 0)
    }
}

/// Errors raised while browsing, archiving, restoring, or trashing vault clips.
public enum ClipVaultBrowseError: Error, LocalizedError, Equatable, Sendable {
    case invalidRelativePath(String)
    case fileNotFound(String)
    case moveFailed(String)
    case trashFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRelativePath(let path):
            return "摘录路径无效或越界：\(path)"
        case .fileNotFound(let path):
            return "未找到摘录文件：\(path)"
        case .moveFailed(let detail):
            return "移动摘录文件失败：\(detail)"
        case .trashFailed(let detail):
            return "移到废纸篓失败：\(detail)"
        }
    }
}
