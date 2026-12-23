import Foundation

/// Reverse parser for `ClipMarkdownBuilder` 11-field Frontmatter and Markdown body sections,
/// with graceful fallback for plain `.md` files lacking structured frontmatter.
public enum ClipMarkdownParser: Sendable {
    public static func parse(
        markdown: String,
        relativePath: String,
        fullPath: String,
        modifiedAt: Date = Date()
    ) -> ClipVaultItem {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let (fields, rawBody, hasFrontmatter) = splitFrontmatter(normalized)
        let filename = (relativePath as NSString).lastPathComponent
        let isArchived = relativePath.hasPrefix("archive/") || relativePath == "archive"

        let cleanBody = stripTrailingSourceFooter(rawBody)
        let sections = splitBodySections(cleanBody)

        let rawTitle = fields["title"] ?? ""
        let stemFallback = ClipAtomicVaultWriter.splitFilename(filename).stem
        let resolvedTitle = !rawTitle.isEmpty
            ? rawTitle
            : fallbackTitle(from: sections.excerpt.isEmpty ? cleanBody : sections.excerpt, stem: stemFallback)

        let createdAtIso = fields["created_at"] ?? ""
        let createdAt = parseISO8601(createdAtIso)
        let tags = parseYAMLTags(fields["tags"] ?? "")
        let selectionType = fields["selection_type"].flatMap(ClipSelectionType.init(rawValue:))
        let hasThought = (fields["has_thought"]?.lowercased() == "true") || !sections.thought.isEmpty

        let knownClipKeys: Set<String> = ["created_at", "source_type", "selection_type", "source_url"]
        let isStructured = hasFrontmatter && fields.keys.contains(where: { knownClipKeys.contains($0) })

        return ClipVaultItem(
            relativePath: relativePath,
            fullPath: fullPath,
            filename: filename,
            isArchived: isArchived,
            title: resolvedTitle,
            createdAt: createdAt,
            createdAtIso: createdAtIso,
            modifiedAt: modifiedAt,
            sourceUrl: fields["source_url"] ?? "",
            sourceTitle: fields["source_title"] ?? "",
            site: fields["site"] ?? "",
            selectionType: selectionType,
            hasThought: hasThought,
            tags: tags,
            sourceType: fields["source_type"] ?? "",
            sourceApp: fields["source_app"] ?? "",
            sourceBundleId: fields["source_bundle_id"] ?? "",
            excerptMarkdown: sections.excerpt,
            contextMarkdown: sections.context,
            thoughtMarkdown: sections.thought,
            rawBodyMarkdown: cleanBody,
            isStructuredClip: isStructured
        )
    }

    private static func splitFrontmatter(_ text: String) -> ([String: String], String, Bool) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else {
            return ([:], text.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }
        guard let closingIdx = lines.dropFirst().firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "---"
        }) else {
            return ([:], text.trimmingCharacters(in: .whitespacesAndNewlines), false)
        }

        var fields: [String: String] = [:]
        for line in lines[1..<closingIdx] {
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            fields[key] = key == "tags" ? rawVal : unquoteYAMLString(rawVal)
        }
        let body = lines[(closingIdx + 1)...].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (fields, body, true)
    }

    private static func splitBodySections(_ body: String) -> (excerpt: String, context: String, thought: String) {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var current: String = "excerpt"
        var excerptLines: [String] = []
        var contextLines: [String] = []
        var thoughtLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "## 上下文" {
                current = "context"
                continue
            }
            if trimmed == "## 感想" {
                current = "thought"
                continue
            }
            switch current {
            case "context": contextLines.append(line)
            case "thought": thoughtLines.append(line)
            default: excerptLines.append(line)
            }
        }

        let excerptRaw = excerptLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let contextRaw = contextLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let thoughtRaw = thoughtLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            excerpt: unquoteBlockquoteIfUniform(excerptRaw),
            context: unquoteBlockquoteIfUniform(contextRaw),
            thought: thoughtRaw
        )
    }

    private static func stripTrailingSourceFooter(_ body: String) -> String {
        let marker = "\n\n---\n\n来源："
        if let range = body.range(of: marker, options: .backwards) {
            return String(body[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if body.hasPrefix("---\n\n来源：") {
            return ""
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unquoteBlockquoteIfUniform(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty, nonEmpty.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }) else {
            return text
        }
        return lines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("> ") { return String(trimmed.dropFirst(2)) }
            if trimmed == ">" { return "" }
            if trimmed.hasPrefix(">") { return String(trimmed.dropFirst()) }
            return line
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func unquoteYAMLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else {
            if trimmed.count >= 2, trimmed.hasPrefix("'"), trimmed.hasSuffix("'") {
                return String(trimmed.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            }
            return trimmed
        }
        let inner = trimmed.dropFirst().dropLast()
        var result = ""
        result.reserveCapacity(inner.count)
        var escaped = false
        for ch in inner {
            if escaped {
                switch ch {
                case "n": result.append("\n")
                case "r": result.append("\r")
                case "t": result.append("\t")
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                default: result.append("\\"); result.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                result.append(ch)
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    private static func parseYAMLTags(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else {
            return ClipMarkdownBuilder.parseTags(unquoteYAMLString(trimmed))
        }
        let inner = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        guard !inner.isEmpty else { return [] }

        var tokens: [String] = []
        var buf = ""
        var inQuotes = false
        var escaped = false
        for ch in inner {
            if escaped {
                buf.append(ch); escaped = false; continue
            }
            if ch == "\\" && inQuotes {
                buf.append(ch); escaped = true; continue
            }
            if ch == "\"" {
                inQuotes.toggle(); buf.append(ch); continue
            }
            if ch == "," && !inQuotes {
                let item = unquoteYAMLString(buf).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty { tokens.append(item) }
                buf = ""
                continue
            }
            buf.append(ch)
        }
        let last = unquoteYAMLString(buf).trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { tokens.append(last) }
        return tokens
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = frac.date(from: trimmed) { return date }
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        return std.date(from: trimmed)
    }

    private static func fallbackTitle(from text: String, stem: String) -> String {
        for rawLine in text.split(separator: "\n") {
            let clean = String(rawLine).drop(while: { $0.isWhitespace || ">#*-`".contains($0) })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                return clean.count > 60 ? "\(clean.prefix(60))…" : clean
            }
        }
        return stem.isEmpty ? "未命名摘录" : stem
    }
}
