import Foundation

/// Codec for `focal_project.md` (and legacy `_project.md`) directory metadata files.
public enum ProjectNodeCodec {
    public static let metaFileName = "focal_project.md"
    public static let legacyMetaFileName = "_project.md"

    /// Returns `true` when `fileName` is `focal_project.md` or legacy `_project.md`.
    public static func isProjectMetaFile(_ fileName: String) -> Bool {
        fileName == metaFileName || fileName == legacyMetaFileName
    }

    /// Normalizes a project directory path, stripping trailing `focal_project.md` or `_project.md`.
    public static func normalizeProjectPath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/\(metaFileName)") {
            path = String(path.dropLast("/\(metaFileName)".count))
        } else if path == metaFileName {
            path = ""
        }
        return ProjectNode.normalizePath(path)
    }

    /// Builds an inferred `ProjectNode` for a directory when no `focal_project.md` exists.
    public static func inferred(
        projectPath: String,
        mountID: String? = nil,
        parentProjectID: String? = nil
    ) -> ProjectNode {
        ProjectNode(
            projectPath: normalizeProjectPath(projectPath),
            hasMetaFile: false,
            parentProjectID: parentProjectID,
            mountID: mountID
        )
    }

    /// Parses a `focal_project.md` (or legacy `_project.md`) file into a `ProjectNode`.
    public static func parse(
        data: Data,
        projectPath: String,
        metaMtime: Double = 0,
        mountID: String? = nil
    ) throws -> ProjectNode {
        guard let text = String(data: data, encoding: .utf8) else { throw PathCCodecError.invalidUTF8 }
        let eol: LineEnding = text.contains("\r\n") ? .crlf : .lf
        let split = TaskFrontmatterYAML.splitFrontmatter(data: data)
        let parsed = TaskFrontmatterYAML.parseYAMLMapV2(split.frontmatterBody)
        let s = parsed.scalars
        let customCols = parsed.list(for: "custom_columns")
        let normalized = normalizeProjectPath(projectPath)
        let fallbackSlug = normalized.split(separator: "/").last.map(String.init) ?? ""
        let resolvedTitle = s["title"].flatMap { $0.isEmpty ? nil : $0 } ?? (fallbackSlug.isEmpty ? "root" : fallbackSlug)
        let projectID = TaskFrontmatterYAML.emptyToNil(s["id"])
        let parentProjectID = TaskFrontmatterYAML.emptyToNil(s["parent_id"])
        let management = TaskFrontmatterYAML.parseProjectManagement(parsed)
        return ProjectNode(
            projectPath: normalized,
            slug: fallbackSlug,
            title: resolvedTitle,
            status: s["status"].flatMap { $0.isEmpty ? nil : $0 } ?? "active",
            orderKey: s["order"].flatMap { $0.isEmpty ? nil : $0 } ?? "a0",
            icon: s["icon"].flatMap { $0.isEmpty ? nil : $0 },
            customColumns: customCols,
            bodyMarkdown: String(data: split.bodyBytes, encoding: .utf8) ?? "",
            hasMetaFile: true,
            metaMtime: metaMtime,
            frontmatter: s,
            lineEnding: eol,
            rawFrontmatter: split.rawFrontmatter,
            projectID: projectID,
            parentProjectID: parentProjectID,
            mountID: mountID,
            management: management
        )
    }

    /// Serializes a `ProjectNode` into canonical `focal_project.md` YAML + body bytes.
    public static func serialize(_ node: ProjectNode) -> Data {
        let eol = node.lineEnding.rawValue
        let mg = node.management
        var lines: [String] = ["---"]
        if let schemaV = mg?.schemaVersion {
            lines.append("schema_v: \(schemaV)")
        } else if mg != nil {
            lines.append("schema_v: \(ProjectManagementMeta.currentSchemaVersion)")
        }
        let resolvedID = node.projectID.flatMap { $0.isEmpty ? nil : $0 }
            ?? node.frontmatter["id"].flatMap { $0.isEmpty ? nil : $0 }
        if let id = resolvedID {
            lines.append("id: \(id)")
        }
        let resolvedParent = node.parentProjectID.flatMap { $0.isEmpty ? nil : $0 }
            ?? node.frontmatter["parent_id"].flatMap { $0.isEmpty ? nil : $0 }
            ?? ""
        lines.append("parent_id: \(resolvedParent.isEmpty ? "\"\"" : TaskFrontmatterCodec.yamlQuote(resolvedParent))")
        if let code = mg?.code, !code.isEmpty {
            lines.append("code: \(TaskFrontmatterCodec.yamlQuote(code))")
        }
        lines.append("title: \(TaskFrontmatterCodec.yamlQuote(node.title))")
        lines.append("status: \(node.status)")
        lines.append("order: \(node.orderKey)")
        if let icon = node.icon, !icon.isEmpty { lines.append("icon: \(TaskFrontmatterCodec.yamlQuote(icon))") }
        TaskFrontmatterYAML.appendList("custom_columns", node.customColumns, into: &lines)
        TaskFrontmatterYAML.appendProjectManagementLines(mg, into: &lines)
        if let custom = mg?.custom, !custom.isEmpty {
            lines.append("custom:")
            for k in custom.keys.sorted() {
                if let v = custom[k] { lines.append("  \(k): \(TaskFrontmatterCodec.yamlQuote(v))") }
            }
        }
        let reserved: Set<String> = Set([
            "id", "parent_id", "title", "status", "order", "icon", "custom_columns",
        ]).union(TaskFrontmatterYAML.projectManagementKnownKeys)
        for k in node.frontmatter.keys.sorted() where !reserved.contains(k) {
            if let v = node.frontmatter[k] { lines.append("\(k): \(TaskFrontmatterCodec.yamlQuote(v))") }
        }
        lines.append("---")
        let fm = lines.joined(separator: eol) + eol
        let combined = node.bodyMarkdown.isEmpty ? fm : "\(fm)\(eol)\(node.bodyMarkdown)"
        return Data(combined.utf8)
    }

    /// Losslessly injects a missing 6-char `id` into `focal_project.md` while keeping body bytes untouched.
    public static func healMissingIDIfNeeded(
        data: Data,
        projectPath: String,
        metaMtime: Double = 0,
        mountID: String? = nil,
        generator: CrockfordBase32Generator = CrockfordBase32Generator()
    ) throws -> (data: Data, node: ProjectNode, didHeal: Bool) {
        let current = try parse(data: data, projectPath: projectPath, metaMtime: metaMtime, mountID: mountID)
        if let existing = current.projectID, !existing.isEmpty {
            return (data, current, false)
        }
        let newID = generator.generate().rawValue
        let patched = try TaskFrontmatterYAML.patchMetadataLines(
            data: data,
            requireID: true,
            newID: newID,
            ensureParentIDKey: false,
            defaultParentID: nil,
            promoteToTask: false,
            fallbackTitle: current.title
        )
        let healedNode = try parse(data: patched.data, projectPath: projectPath, metaMtime: metaMtime, mountID: mountID)
        return (patched.data, healedNode, patched.didChange)
    }
}
