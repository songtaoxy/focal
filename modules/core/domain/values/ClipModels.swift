import Foundation

/// Directory layout strategy compatible with `desktop-clip-md` and `web-clip-md`.
public enum ClipDirectoryMode: String, Codable, CaseIterable, Sendable {
    case flat
    case yearMonth = "year_month"
    case site

    public var displayName: String {
        switch self {
        case .flat: return "平铺 (flat)"
        case .yearMonth: return "按年月 (YYYY/MM)"
        case .site: return "按来源 (site)"
        }
    }
}

/// Granularity of the captured excerpt.
public enum ClipSelectionType: String, Codable, CaseIterable, Sendable {
    case word
    case sentence
    case paragraph

    public var displayName: String {
        switch self {
        case .word: return "单词"
        case .sentence: return "句子"
        case .paragraph: return "段落"
        }
    }

    /// Classifies raw clipboard text into `.word`, `.sentence`, or `.paragraph`.
    public static func classify(_ text: String) -> ClipSelectionType {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("\n") || trimmed.count > 160 {
            return .paragraph
        }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        if tokens.count <= 3 && trimmed.count <= 32 && !trimmed.contains("。") && !trimmed.contains(".") {
            return .word
        }
        return .sentence
    }
}

/// Preferred excerpt representation inside the generated Markdown body.
public enum ClipFormatMode: String, Codable, CaseIterable, Sendable {
    case markdown
    case plainText

    public var displayName: String {
        switch self {
        case .markdown: return "Markdown"
        case .plainText: return "纯文本"
        }
    }
}

/// Provenance metadata emitted into YAML Frontmatter (`desktop-clip-md` 11-field schema).
public struct ClipSourceMeta: Codable, Equatable, Hashable, Sendable {
    public var sourceType: String
    public var sourceApp: String
    public var sourceBundleId: String
    public var windowTitle: String
    public var site: String
    public var sourceUrl: String

    public init(
        sourceType: String = "ios",
        sourceApp: String = "",
        sourceBundleId: String = "",
        windowTitle: String = "",
        site: String = "ios",
        sourceUrl: String = ""
    ) {
        self.sourceType = sourceType
        self.sourceApp = sourceApp
        self.sourceBundleId = sourceBundleId
        self.windowTitle = windowTitle
        self.site = site
        self.sourceUrl = sourceUrl
    }
}

/// Complete input payload used to render a `desktop-clip-md`-compatible `.md` file.
public struct ClipMarkdownPayload: Equatable, Sendable {
    public var title: String
    public var createdAt: Date
    public var sourceUrl: String
    public var sourceTitle: String
    public var site: String
    public var selectionType: ClipSelectionType
    public var content: String
    public var context: String
    public var includeContext: Bool
    public var thought: String
    public var tags: String
    public var quoteExcerpt: Bool
    public var sourceType: String
    public var sourceApp: String
    public var sourceBundleId: String

    public init(
        title: String = "",
        createdAt: Date = Date(),
        sourceUrl: String = "",
        sourceTitle: String = "",
        site: String = "ios",
        selectionType: ClipSelectionType = .paragraph,
        content: String,
        context: String = "",
        includeContext: Bool = true,
        thought: String = "",
        tags: String = "",
        quoteExcerpt: Bool = false,
        sourceType: String = "ios",
        sourceApp: String = "",
        sourceBundleId: String = ""
    ) {
        self.title = title
        self.createdAt = createdAt
        self.sourceUrl = sourceUrl
        self.sourceTitle = sourceTitle
        self.site = site
        self.selectionType = selectionType
        self.content = content
        self.context = context
        self.includeContext = includeContext
        self.thought = thought
        self.tags = tags
        self.quoteExcerpt = quoteExcerpt
        self.sourceType = sourceType
        self.sourceApp = sourceApp
        self.sourceBundleId = sourceBundleId
    }
}

/// User preferences persisted for iCloud Markdown clipping.
public struct ClipSettings: Codable, Equatable, Sendable {
    public var dirMode: ClipDirectoryMode
    public var defaultTags: String
    public var quoteExcerpt: Bool
    public var includeContext: Bool
    public var preferredFormat: ClipFormatMode
    public var capsuleEnabled: Bool
    public var alsoCreateInboxTask: Bool
    public var subfolderName: String
    public var macHotkeyEnabled: Bool
    public var macSelectionPopoverEnabled: Bool

    public init(
        dirMode: ClipDirectoryMode = .flat,
        defaultTags: String = "",
        quoteExcerpt: Bool = false,
        includeContext: Bool = true,
        preferredFormat: ClipFormatMode = .markdown,
        capsuleEnabled: Bool = true,
        alsoCreateInboxTask: Bool = false,
        subfolderName: String = "Clips",
        macHotkeyEnabled: Bool = true,
        macSelectionPopoverEnabled: Bool = true
    ) {
        self.dirMode = dirMode
        self.defaultTags = defaultTags
        self.quoteExcerpt = quoteExcerpt
        self.includeContext = includeContext
        self.preferredFormat = preferredFormat
        self.capsuleEnabled = capsuleEnabled
        self.alsoCreateInboxTask = alsoCreateInboxTask
        self.subfolderName = subfolderName
        self.macHotkeyEnabled = macHotkeyEnabled
        self.macSelectionPopoverEnabled = macSelectionPopoverEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case dirMode, defaultTags, quoteExcerpt, includeContext, preferredFormat
        case capsuleEnabled, alsoCreateInboxTask, subfolderName
        case macHotkeyEnabled, macSelectionPopoverEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dirMode = try c.decodeIfPresent(ClipDirectoryMode.self, forKey: .dirMode) ?? .flat
        self.defaultTags = try c.decodeIfPresent(String.self, forKey: .defaultTags) ?? ""
        self.quoteExcerpt = try c.decodeIfPresent(Bool.self, forKey: .quoteExcerpt) ?? false
        self.includeContext = try c.decodeIfPresent(Bool.self, forKey: .includeContext) ?? true
        self.preferredFormat = try c.decodeIfPresent(ClipFormatMode.self, forKey: .preferredFormat) ?? .markdown
        self.capsuleEnabled = try c.decodeIfPresent(Bool.self, forKey: .capsuleEnabled) ?? true
        self.alsoCreateInboxTask = try c.decodeIfPresent(Bool.self, forKey: .alsoCreateInboxTask) ?? false
        self.subfolderName = try c.decodeIfPresent(String.self, forKey: .subfolderName) ?? "Clips"
        self.macHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .macHotkeyEnabled) ?? true
        self.macSelectionPopoverEnabled = try c.decodeIfPresent(Bool.self, forKey: .macSelectionPopoverEnabled) ?? true
    }
}
