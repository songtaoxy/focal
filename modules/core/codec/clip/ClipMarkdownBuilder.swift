import Foundation

/// Pure Swift 6 Markdown document, timestamp, and slug builder for Focal clip files.
public enum ClipMarkdownBuilder: Sendable {
    public struct TimestampParts: Equatable, Sendable {
        public let year: String
        public let month: String
        public let day: String
        public let stamp: String
        public let isoLocal: String
    }

    private static let illegalChars = CharacterSet(charactersIn: "\\/:*?\"<>|\u{007F}")
        .union(.controlCharacters)
    private static let separatorChars = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "_.,;!?()[]{}'\"`~@#$%^&+="))

    /// Formats local timestamp stamp (`YYYYMMDD-HHmmss`) and offset ISO-8601 (`YYYY-MM-DDTHH:mm:ss+09:00`).
    public static func formatTimestampParts(
        _ date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> TimestampParts {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let y = String(format: "%04d", comps.year ?? 1970)
        let m = String(format: "%02d", comps.month ?? 1)
        let d = String(format: "%02d", comps.day ?? 1)
        let hh = String(format: "%02d", comps.hour ?? 0)
        let mm = String(format: "%02d", comps.minute ?? 0)
        let ss = String(format: "%02d", comps.second ?? 0)

        let offsetSec = timeZone.secondsFromGMT(for: date)
        let sign = offsetSec >= 0 ? "+" : "-"
        let absMin = abs(offsetSec) / 60
        let offH = String(format: "%02d", absMin / 60)
        let offM = String(format: "%02d", absMin % 60)

        return TimestampParts(
            year: y,
            month: m,
            day: d,
            stamp: "\(y)\(m)\(d)-\(hh)\(mm)\(ss)",
            isoLocal: "\(y)-\(m)-\(d)T\(hh):\(mm):\(ss)\(sign)\(offH):\(offM)"
        )
    }

    /// Sanitizes text into a filesystem-safe slug (`<= maxLength` characters), preserving CJK & lowercase ASCII.
    public static func sanitizeSlug(_ text: String, maxLength: Int = 40) -> String {
        let normalized = text.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "clip" }

        var out = ""
        out.reserveCapacity(min(normalized.count, maxLength + 8))
        var pendingHyphen = false

        for ch in normalized {
            let scalars = ch.unicodeScalars
            let isIllegal = scalars.allSatisfy { illegalChars.contains($0) }
            let isSep = scalars.allSatisfy { separatorChars.contains($0) }
            if isIllegal || isSep || ch == "-" {
                if !out.isEmpty { pendingHyphen = true }
                continue
            }
            if pendingHyphen {
                out.append("-")
                pendingHyphen = false
            }
            if ch.isASCII {
                out.append(contentsOf: String(ch).lowercased())
            } else {
                out.append(ch)
            }
        }

        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        guard !trimmed.isEmpty else { return "clip" }
        if trimmed.count > maxLength {
            let prefix = String(trimmed.prefix(maxLength))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-."))
            return prefix.isEmpty ? "clip" : prefix
        }
        return trimmed
    }

    /// Builds `YYYYMMDD-HHmmss-<slug>.md` matching `desktop-clip-md`.
    public static func buildBaseFilename(
        title: String = "",
        excerpt: String = "",
        createdAt: Date = Date(),
        slugOverride: String = "",
        timeZone: TimeZone = .current
    ) -> String {
        let parts = formatTimestampParts(createdAt, timeZone: timeZone)
        let explicitSlug = slugOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if !explicitSlug.isEmpty {
            candidate = explicitSlug
        } else if !explicitTitle.isEmpty {
            candidate = explicitTitle
        } else {
            let first = firstMeaningfulLine(excerpt)
            candidate = first.isEmpty ? "clip" : first
        }
        return "\(parts.stamp)-\(sanitizeSlug(candidate, maxLength: 40)).md"
    }

    /// Resolves target subdirectory segments according to `ClipDirectoryMode`.
    public static func resolveSubDir(
        dirMode: ClipDirectoryMode,
        site: String,
        createdAt: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [String] {
        switch dirMode {
        case .flat:
            return []
        case .yearMonth:
            let parts = formatTimestampParts(createdAt, timeZone: timeZone)
            return [parts.year, parts.month]
        case .site:
            let clean = sanitizeSlug(site.isEmpty ? "ios" : site, maxLength: 20)
            return [clean.isEmpty ? "ios" : clean]
        }
    }

    /// Derives a concise title (`<= 60` chars) from explicit title, excerpt first line, or source title.
    public static func deriveTitle(title: String, excerpt: String, sourceTitle: String) -> String {
        let explicit = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }

        for rawLine in excerpt.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            let stripped = stripMarkdownLeadAndLinks(String(rawLine))
            if !stripped.isEmpty {
                return stripped.count > 60 ? "\(stripped.prefix(60))…" : stripped
            }
        }

        let fallback = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "iOS Clip" : fallback
    }

    /// Builds the full Frontmatter (`clip: Y`, 6-char `id`, `parent_id: ""`, and clip fields) + Markdown body.
    public static func buildDocument(
        _ payload: ClipMarkdownPayload,
        timeZone: TimeZone = .current,
        recordID: AnchorID? = nil,
        parentID: String = ""
    ) -> String {
        let parts = formatTimestampParts(payload.createdAt, timeZone: timeZone)
        let trimmedContent = payload.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedThought = payload.thought.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContext = payload.context.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeUrl = payload.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeSourceTitle = payload.sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = deriveTitle(
            title: payload.title,
            excerpt: trimmedContent,
            sourceTitle: safeSourceTitle
        )
        let resolvedSite = payload.site.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSite = resolvedSite.isEmpty ? "ios" : resolvedSite
        let sourceApp = payload.sourceApp.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedID = recordID ?? CrockfordBase32Generator().generate()

        let frontmatter = renderFrontmatter(
            recordID: resolvedID,
            parentID: parentID,
            resolvedTitle: resolvedTitle,
            parts: parts,
            safeUrl: safeUrl,
            safeSourceTitle: safeSourceTitle,
            finalSite: finalSite,
            selectionType: payload.selectionType,
            hasThought: !trimmedThought.isEmpty,
            tagsInput: payload.tags,
            sourceType: payload.sourceType,
            sourceApp: sourceApp,
            sourceBundleId: payload.sourceBundleId
        )

        var sections: [String] = [frontmatter]
        let excerptBlock = payload.quoteExcerpt ? asBlockquote(trimmedContent) : trimmedContent
        if !excerptBlock.isEmpty {
            sections.append(excerptBlock)
        }
        if payload.selectionType == .word && payload.includeContext
            && !trimmedContext.isEmpty && trimmedContext != trimmedContent {
            sections.append("## 上下文\n\n\(asBlockquote(trimmedContext))")
        }
        if !trimmedThought.isEmpty {
            sections.append("## 感想\n\n\(trimmedThought)")
        }
        let label = !safeSourceTitle.isEmpty ? safeSourceTitle : (!sourceApp.isEmpty ? sourceApp : (!safeUrl.isEmpty ? safeUrl : "iPhone 剪贴板"))
        let sourcePart = safeUrl.isEmpty ? label : "[\(label)](\(safeUrl))"
        sections.append("---\n\n来源：\(sourcePart) · 摘录时间：\(parts.isoLocal)")

        return sections.joined(separator: "\n\n") + "\n"
    }

    private static func asBlockquote(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                line.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> \(line)"
            }
            .joined(separator: "\n")
    }

    private static func firstMeaningfulLine(_ text: String) -> String {
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
            let trimmed = raw.drop(while: { $0.isWhitespace || ">#*-`".contains($0) })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    private static func stripMarkdownLeadAndLinks(_ line: String) -> String {
        let dropped = String(line.drop(while: { $0.isWhitespace || ">#*-`".contains($0) }))
        let unwrapped = dropped.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^)]+\)"#,
            with: "$1",
            options: .regularExpression
        )
        return unwrapped.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
