import Foundation

extension ClipMarkdownBuilder {
    /// Escapes a double-quoted YAML scalar identically to `web-clip-md`.
    public static func escapeYAMLString(_ value: String) -> String {
        var escaped = "\""
        escaped.reserveCapacity(value.count + 4)
        for ch in value {
            switch ch {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\r": escaped.append("\\r")
            case "\n": escaped.append("\\n")
            case "\t": escaped.append("\\t")
            default: escaped.append(ch)
            }
        }
        escaped.append("\"")
        return escaped
    }

    /// Parses comma-separated (ASCII `,` or Chinese `，`) tags, stripping leading `#` and deduplicating.
    public static func parseTags(_ input: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for piece in input.split(whereSeparator: { $0 == "," || $0 == "，" }) {
            var cleaned = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            while cleaned.hasPrefix("#") { cleaned.removeFirst() }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty && seen.insert(cleaned).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    /// Renders canonical clip YAML Frontmatter with explicit `clip: Y`, 6-char `id`, and `parent_id`.
    static func renderFrontmatter(
        recordID: AnchorID,
        parentID: String,
        resolvedTitle: String,
        parts: TimestampParts,
        safeUrl: String,
        safeSourceTitle: String,
        finalSite: String,
        selectionType: ClipSelectionType,
        hasThought: Bool,
        tagsInput: String,
        sourceType: String,
        sourceApp: String,
        sourceBundleId: String
    ) -> String {
        let tags = parseTags(tagsInput)
        let tagsYAML = tags.isEmpty ? "[]" : "[\(tags.map(escapeYAMLString).joined(separator: ", "))]"
        let trimmedParent = parentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let parentYAML = trimmedParent.isEmpty ? "\"\"" : escapeYAMLString(trimmedParent)

        return [
            "---",
            "clip: Y",
            "id: \(recordID.rawValue)",
            "parent_id: \(parentYAML)",
            "title: \(escapeYAMLString(resolvedTitle))",
            "created_at: \(escapeYAMLString(parts.isoLocal))",
            "source_url: \(escapeYAMLString(safeUrl))",
            "source_title: \(escapeYAMLString(safeSourceTitle.isEmpty ? resolvedTitle : safeSourceTitle))",
            "site: \(escapeYAMLString(finalSite))",
            "selection_type: \(escapeYAMLString(selectionType.rawValue))",
            "has_thought: \(hasThought ? "true" : "false")",
            "tags: \(tagsYAML)",
            "source_type: \(escapeYAMLString(sourceType.isEmpty ? "ios" : sourceType))",
            "source_app: \(escapeYAMLString(sourceApp.isEmpty ? finalSite : sourceApp))",
            "source_bundle_id: \(escapeYAMLString(sourceBundleId.trimmingCharacters(in: .whitespacesAndNewlines)))",
            "---",
        ].joined(separator: "\n")
    }
}
