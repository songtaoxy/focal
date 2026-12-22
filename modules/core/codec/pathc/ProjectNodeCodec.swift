import Foundation

/// Codec for optional `_project.md` metadata files describing hierarchical project directories.
public enum ProjectNodeCodec {
    /// Builds an inferred `ProjectNode` for a directory under `areas/` when no `_project.md` exists.
    public static func inferred(projectPath: String) -> ProjectNode {
        ProjectNode(projectPath: projectPath, hasMetaFile: false)
    }

    /// Parses a `_project.md` file into a `ProjectNode`.
    public static func parse(data: Data, projectPath: String, metaMtime: Double = 0) throws -> ProjectNode {
        guard let text = String(data: data, encoding: .utf8) else { throw PathCCodecError.invalidUTF8 }
        let eol: LineEnding = text.contains("\r\n") ? .crlf : .lf
        let (fmBody, rawFM, body) = split(text)
        let parsed = TaskFrontmatterCodec.parseYAMLMap(fmBody)
        let s = parsed.scalars
        let customCols = parseList(s["custom_columns"])
        let normalized = ProjectNode.normalizePath(projectPath)
        let fallbackSlug = normalized.split(separator: "/").last.map(String.init) ?? ""
        return ProjectNode(
            projectPath: normalized,
            slug: fallbackSlug,
            title: s["title"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSlug,
            status: s["status"].flatMap { $0.isEmpty ? nil : $0 } ?? "active",
            orderKey: s["order"].flatMap { $0.isEmpty ? nil : $0 } ?? "a0",
            icon: s["icon"].flatMap { $0.isEmpty ? nil : $0 },
            customColumns: customCols,
            bodyMarkdown: body,
            hasMetaFile: true,
            metaMtime: metaMtime,
            frontmatter: s,
            lineEnding: eol,
            rawFrontmatter: rawFM
        )
    }

    /// Serializes a `ProjectNode` into `_project.md` bytes.
    public static func serialize(_ node: ProjectNode) -> Data {
        let eol = node.lineEnding.rawValue
        var lines: [String] = ["---"]
        if let id = node.frontmatter["id"], !id.isEmpty { lines.append("id: \(id)") }
        lines.append("title: \(TaskFrontmatterCodec.yamlQuote(node.title))")
        lines.append("status: \(node.status)")
        lines.append("order: \(node.orderKey)")
        if let icon = node.icon, !icon.isEmpty { lines.append("icon: \(TaskFrontmatterCodec.yamlQuote(icon))") }
        if !node.customColumns.isEmpty {
            let cols = node.customColumns.map(TaskFrontmatterCodec.yamlQuote).joined(separator: ", ")
            lines.append("custom_columns: [\(cols)]")
        }
        let reserved: Set<String> = ["id", "title", "status", "order", "icon", "custom_columns"]
        for k in node.frontmatter.keys.sorted() where !reserved.contains(k) {
            if let v = node.frontmatter[k] { lines.append("\(k): \(TaskFrontmatterCodec.yamlQuote(v))") }
        }
        lines.append("---")
        let fm = lines.joined(separator: eol) + eol
        let combined = node.bodyMarkdown.isEmpty ? fm : "\(fm)\(eol)\(node.bodyMarkdown)"
        return Data(combined.utf8)
    }

    private static func split(_ text: String) -> (fm: String, raw: String, body: String) {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else {
            return ("", "", text)
        }
        for idx in 1..<lines.count {
            if lines[idx].trimmingCharacters(in: .whitespaces) == "---" {
                let fm = lines[1..<idx].map(String.init).joined(separator: "\n")
                let raw = lines[0...idx].map(String.init).joined(separator: "\n")
                let bodyStart = idx + 1
                var bodyLines = lines[bodyStart...].map(String.init)
                if bodyLines.first?.isEmpty == true { bodyLines.removeFirst() }
                return (fm, raw, bodyLines.joined(separator: "\n"))
            }
        }
        return ("", "", text)
    }

    private static func parseList(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("[") && t.hasSuffix("]") else { return [] }
        return t.dropFirst().dropLast()
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
            .filter { !$0.isEmpty }
    }
}
