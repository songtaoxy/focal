import Foundation

/// App family classification used to clean clipboard HTML and format code/terminal excerpts.
public enum ClipAppAdapterKind: String, Codable, Equatable, Sendable {
    case aiChat
    case codeEditor
    case terminal
    case general
}

/// Normalized dual-buffer output produced by `ClipAppAdapters`.
public struct ClipAppAdapterOutput: Equatable, Sendable {
    public var adapterKind: ClipAppAdapterKind
    public var site: String
    public var markdownExcerpt: String
    public var plainTextExcerpt: String
    public var inferredLanguage: String?

    public init(
        adapterKind: ClipAppAdapterKind,
        site: String,
        markdownExcerpt: String,
        plainTextExcerpt: String,
        inferredLanguage: String? = nil
    ) {
        self.adapterKind = adapterKind
        self.site = site
        self.markdownExcerpt = markdownExcerpt
        self.plainTextExcerpt = plainTextExcerpt
        self.inferredLanguage = inferredLanguage
    }
}

/// Pure Swift 6 desktop app adapter for AI chat clients, code editors, and terminals.
public enum ClipAppAdapters: Sendable {
    static let knownLanguages: Set<String> = [
        "swift", "python", "py", "javascript", "js", "typescript", "ts", "tsx", "jsx",
        "mjs", "cjs", "bash", "sh", "zsh", "fish", "shell", "json", "yaml", "yml",
        "toml", "xml", "html", "css", "scss", "sql", "rust", "rs", "go", "java",
        "kotlin", "kt", "c", "cpp", "cc", "cxx", "h", "hpp", "objc", "ruby", "rb",
        "php", "perl", "lua", "r", "scala", "dart", "elixir", "haskell", "graphql",
        "dockerfile", "makefile", "cmake", "diff", "markdown", "md", "text", "plaintext",
    ]

    private static let extensionToLanguage: [String: String] = [
        "swift": "swift", "py": "python", "pyw": "python", "js": "javascript",
        "mjs": "javascript", "cjs": "javascript", "jsx": "jsx", "ts": "typescript",
        "mts": "typescript", "cts": "typescript", "tsx": "tsx", "sh": "bash",
        "bash": "bash", "zsh": "zsh", "fish": "fish", "json": "json", "jsonc": "json",
        "yaml": "yaml", "yml": "yaml", "toml": "toml", "xml": "xml", "plist": "xml",
        "html": "html", "htm": "html", "css": "css", "scss": "scss", "less": "less",
        "sql": "sql", "rs": "rust", "go": "go", "java": "java", "kt": "kotlin",
        "kts": "kotlin", "c": "c", "h": "c", "cpp": "cpp", "cc": "cpp", "cxx": "cpp",
        "hpp": "cpp", "m": "objectivec", "mm": "objectivec", "rb": "ruby", "php": "php",
        "lua": "lua", "dart": "dart", "vue": "vue", "svelte": "svelte",
        "proto": "protobuf", "graphql": "graphql", "gql": "graphql", "dockerfile": "dockerfile",
    ]

    private static let nonCodeExtensions: Set<String> = ["md", "markdown", "txt", "rtf"]

    public static func detectAdapter(
        appName: String,
        bundleId: String
    ) -> (kind: ClipAppAdapterKind, site: String) {
        let nameLower = appName.lowercased()
        let bundleLower = bundleId.lowercased()

        if nameLower.contains("antigravity") || bundleLower.contains("antigravity") {
            return (.aiChat, "antigravity")
        }
        if nameLower.contains("codex") || bundleLower.contains("codex")
            || bundleLower.contains("openai") || nameLower.contains("chatgpt") {
            return (.aiChat, nameLower.contains("chatgpt") ? "chatgpt" : "codex")
        }
        if nameLower.contains("claude") || bundleLower.contains("anthropic") {
            return (.aiChat, "claude")
        }
        if nameLower.contains("gemini") || bundleLower.contains("gemini") {
            return (.aiChat, "gemini")
        }
        if nameLower.contains("cursor") || (bundleLower.contains("todesktop") && nameLower.contains("cursor")) {
            return (.codeEditor, "cursor")
        }
        if nameLower.contains("visual studio code") || nameLower == "code"
            || bundleLower.contains("com.microsoft.vscode") {
            return (.codeEditor, "vscode")
        }
        if nameLower.contains("windsurf") || bundleLower.contains("windsurf") {
            return (.codeEditor, "windsurf")
        }
        if nameLower.contains("zed") || bundleLower == "dev.zed.zed" {
            return (.codeEditor, "zed")
        }
        if nameLower.contains("xcode") || bundleLower == "com.apple.dt.xcode" {
            return (.codeEditor, "xcode")
        }
        if bundleLower == "com.apple.terminal" || nameLower == "terminal" || nameLower == "终端" {
            return (.terminal, "terminal")
        }
        for (needle, site) in [
            ("iterm", "iterm2"), ("ghostty", "ghostty"), ("warp", "warp"),
            ("alacritty", "alacritty"), ("kitty", "kitty"), ("wezterm", "wezterm"),
        ] where bundleLower.contains(needle) || nameLower.contains(needle) {
            return (.terminal, site)
        }

        let fallback = ClipMarkdownBuilder.sanitizeSlug(appName.isEmpty ? bundleId : appName, maxLength: 20)
        return (.general, fallback.isEmpty ? "desktop" : fallback)
    }

    public static func inferLanguage(fromWindowTitle windowTitle: String) -> String? {
        let trimmed = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"(?:^|[\s/\\—\-:\[(])([A-Za-z0-9_.-]+\.([A-Za-z0-9]+))(?=$|[\s—\-:\])\*,;])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for match in regex.matches(in: trimmed, range: range) {
            guard match.numberOfRanges >= 3,
                  let extRange = Range(match.range(at: 2), in: trimmed) else { continue }
            let ext = String(trimmed[extRange]).lowercased()
            if nonCodeExtensions.contains(ext) { return nil }
            if let lang = extensionToLanguage[ext] { return lang }
        }
        return nil
    }

    public static func preprocessClipboardHTML(_ rawHtml: String, adapter: ClipAppAdapterKind) -> String {
        var html = rawHtml
            .replacingOccurrences(of: "<!--StartFragment-->", with: "")
            .replacingOccurrences(of: "<!--EndFragment-->", with: "")
            .replacingOccurrences(of: #"(?is)<style\b[^>]*>.*?</style>"#, with: "", options: .regularExpression)
        guard adapter == .aiChat else { return html }

        html = html
            .replacingOccurrences(of: #"(?is)<button\b[^>]*>.*?</button>"#, with: "", options: .regularExpression)
            .replacingOccurrences(
                of: #"(?is)<(?:td|span|div)\b[^>]*class\s*=\s*["'][^"']*(?:line-number|line-numbers|hljs-ln-numbers|gutter)[^"']*["'][^>]*>.*?</(?:td|span|div)>"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"(?is)<span\b[^>]*data-line-number\s*=\s*["'][^"']*["'][^>]*>\s*\d+\s*</span>"#,
                with: "",
                options: .regularExpression
            )
        html = preserveCodeLanguageInHtmlHeaders(html)
        html = html.replacingOccurrences(
            of: #"(?i)(<span\b[^>]*class\s*=\s*["'][^"']*katex[^"']*["'][^>]*)\saria-hidden\s*=\s*["']true["']"#,
            with: "$1",
            options: .regularExpression
        )
        return html
    }

    public static func adaptContent(
        html: String?,
        plainText: String,
        sourceMeta: ClipSourceMeta,
        selectionType: ClipSelectionType
    ) -> ClipAppAdapterOutput {
        let detected = detectAdapter(appName: sourceMeta.sourceApp, bundleId: sourceMeta.sourceBundleId)
        let adapterKind = detected.kind
        let site = sourceMeta.site.isEmpty ? detected.site : sourceMeta.site
        let cleanPlain = normalizePlainText(plainText)
        let inferredLang: String? = {
            switch adapterKind {
            case .codeEditor: return inferLanguage(fromWindowTitle: sourceMeta.windowTitle)
            case .terminal: return inferTerminalLanguage(fromWindowTitle: sourceMeta.windowTitle)
            case .aiChat, .general: return nil
            }
        }()

        var md = ""
        if let rawHtml = html, !rawHtml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let prepped = preprocessClipboardHTML(rawHtml, adapter: adapterKind)
            md = ClipHTMLToMarkdown.convert(prepped)
        }
        if md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            md = cleanPlain
        }

        var finalPlain = cleanPlain
        switch adapterKind {
        case .aiChat:
            md = cleanAIChatMarkdown(md)
            finalPlain = cleanAIChatPlainText(cleanPlain)
        case .codeEditor:
            finalPlain = dedentCommonWhitespace(cleanPlain)
            md = formatEditorMarkdown(
                markdownFromHtml: md,
                plainCode: finalPlain,
                language: inferredLang,
                windowTitle: sourceMeta.windowTitle,
                selectionType: selectionType
            )
        case .terminal:
            finalPlain = trimTrailingSpacesPerLine(cleanPlain)
            md = formatTerminalMarkdown(
                plainText: finalPlain,
                language: inferredLang ?? "bash",
                selectionType: selectionType
            )
        case .general:
            md = md.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return ClipAppAdapterOutput(
            adapterKind: adapterKind,
            site: site,
            markdownExcerpt: md,
            plainTextExcerpt: finalPlain,
            inferredLanguage: inferredLang
        )
    }
}
