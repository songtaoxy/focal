import FocalCore
import Foundation

public enum ClipVaultServiceError: Error, LocalizedError, Sendable {
    case emptyExcerpt
    case duplicateDetected(ClipDuplicateMatch)

    public var errorDescription: String? {
        switch self {
        case .emptyExcerpt:
            return "剪贴板中暂无可保存的文本内容"
        case .duplicateDetected(let match):
            return "\(match.kind.reasonDescription)：\(match.entry.relativePath)"
        }
    }
}

/// Request model encapsulating Markdown/plain-text dual buffers and metadata for saving a clip.
public struct ClipDraftRequest: Equatable, Sendable {
    public var title: String
    public var markdownExcerpt: String
    public var plainTextExcerpt: String
    public var formatMode: ClipFormatMode
    public var thought: String
    public var tags: String
    public var sourceUrl: String
    public var sourceTitle: String
    public var sourceApp: String
    public var sourceBundleId: String
    public var site: String
    public var dirMode: ClipDirectoryMode
    public var quoteExcerpt: Bool
    public var includeContext: Bool
    public var contextText: String
    public var slugOverride: String
    public var createdAt: Date

    public init(
        title: String = "",
        markdownExcerpt: String,
        plainTextExcerpt: String = "",
        formatMode: ClipFormatMode = .markdown,
        thought: String = "",
        tags: String = "",
        sourceUrl: String = "",
        sourceTitle: String = "",
        sourceApp: String = "",
        sourceBundleId: String = "",
        site: String = "ios",
        dirMode: ClipDirectoryMode = .flat,
        quoteExcerpt: Bool = false,
        includeContext: Bool = true,
        contextText: String = "",
        slugOverride: String = "",
        createdAt: Date = Date()
    ) {
        self.title = title
        self.markdownExcerpt = markdownExcerpt
        self.plainTextExcerpt = plainTextExcerpt.isEmpty ? markdownExcerpt : plainTextExcerpt
        self.formatMode = formatMode
        self.thought = thought
        self.tags = tags
        self.sourceUrl = sourceUrl
        self.sourceTitle = sourceTitle
        self.sourceApp = sourceApp
        self.sourceBundleId = sourceBundleId
        self.site = site
        self.dirMode = dirMode
        self.quoteExcerpt = quoteExcerpt
        self.includeContext = includeContext
        self.contextText = contextText
        self.slugOverride = slugOverride
        self.createdAt = createdAt
    }

    public var activeExcerpt: String {
        switch formatMode {
        case .markdown:
            let md = markdownExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            return md.isEmpty ? plainTextExcerpt : markdownExcerpt
        case .plainText:
            let plain = plainTextExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            return plain.isEmpty ? markdownExcerpt : plainTextExcerpt
        }
    }
}
