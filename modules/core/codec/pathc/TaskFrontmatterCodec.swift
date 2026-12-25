import Foundation

/// Errors emitted by Path C single-task `.md` Frontmatter parsing or patching.
public enum PathCCodecError: Error, Sendable, Equatable {
    case invalidUTF8
    case missingFrontmatter
    case missingAnchorID(String)
    case unsafeRelativePath(String)
    case fileAlreadyExists(String)
    case taskNotFound(AnchorID)
}

/// Lossless parser, serializer, healer, and targeted Frontmatter patcher for task/clip `.md` files.
public enum TaskFrontmatterCodec {
    static let knownKeys: Set<String> = Set([
        "task", "clip", "id", "project_id", "parent_id", "title", "status", "parent", "section", "order",
        "priority", "tags", "private", "due", "sched", "done",
        "remind", "est", "act", "rec", "custom", "archived_from",
        "created", "updated",
    ]).union(TaskFrontmatterYAML.taskManagementKnownKeys)

    /// Parses a standalone task or clip `.md` file while preserving exact body bytes and legacy `parent`.
    public static func parse(data: Data, filePath: String, fallbackAnchorID: AnchorID? = nil) throws -> TaskFileDocument {
        guard let text = String(data: data, encoding: .utf8) else { throw PathCCodecError.invalidUTF8 }
        let lineEnding: LineEnding = text.contains("\r\n") ? .crlf : .lf
        let split = TaskFrontmatterYAML.splitFrontmatter(data: data)
        let parsed = TaskFrontmatterYAML.parseYAMLMapV2(split.frontmatterBody)
        let s = parsed.scalars
        let anchorID = TaskFrontmatterYAML.emptyToNil(s["id"]).flatMap(AnchorID.init(rawValue:))
            ?? fallbackAnchorID
            ?? TaskTreeKeys.extractAnchorID(fromFileName: filePath)
        guard let resolvedID = anchorID else { throw PathCCodecError.missingAnchorID(filePath) }

        let recordKind: FocalRecordKind
        if TaskFrontmatterYAML.isFlagY(s["task"]) {
            recordKind = .task
        } else if TaskFrontmatterYAML.isFlagY(s["clip"]) {
            recordKind = .clip
        } else {
            recordKind = .task
        }

        let management = TaskFrontmatterYAML.parseTaskManagement(parsed)
        let isV2Header = parsed.presentKeys.contains("project_id") || (management?.schemaVersion ?? 1) >= 2
        let rawProjectID = TaskFrontmatterYAML.emptyToNil(s["project_id"])
        let rawParentID = TaskFrontmatterYAML.emptyToNil(s["parent_id"])
        let rawLegacyParent = TaskFrontmatterYAML.emptyToNil(s["parent"])
        let resolvedProjectID: String? = isV2Header ? rawProjectID : nil
        let resolvedParentProjectID: String? = isV2Header ? rawProjectID : rawParentID
        let resolvedParentAnchorID: AnchorID? = isV2Header
            ? (rawParentID.flatMap(AnchorID.init(rawValue:)) ?? rawLegacyParent.flatMap(AnchorID.init(rawValue:)))
            : (rawLegacyParent.flatMap(AnchorID.init(rawValue:)) ?? rawParentID.flatMap(AnchorID.init(rawValue:)))

        var extras = s.filter { !knownKeys.contains($0.key) }
        if let rawType = TaskFrontmatterYAML.emptyToNil(s["type"]), management?.type == nil {
            extras["type"] = rawType
        }

        let meta = InlineMeta(
            priority: s["priority"].flatMap { $0.isEmpty || $0 == "null" ? nil : Priority(rawValue: $0.lowercased()) },
            tags: parsed.tags,
            isPrivate: TaskFrontmatterYAML.parseBool(s["private"]),
            due: TaskFrontmatterYAML.emptyToNil(s["due"]),
            scheduled: TaskFrontmatterYAML.emptyToNil(s["sched"]),
            done: TaskFrontmatterYAML.emptyToNil(s["done"]),
            remind: TaskFrontmatterYAML.emptyToNil(s["remind"]),
            estimatedMinutes: s["est"].flatMap(Int.init),
            actualMinutes: s["act"].flatMap(Int.init),
            recurrence: TaskFrontmatterYAML.emptyToNil(s["rec"]),
            customColumns: parsed.custom,
            management: management
        )
        return TaskFileDocument(
            anchorID: resolvedID,
            filePath: filePath,
            projectPath: inferProjectPath(fromFilePath: filePath),
            parentAnchorID: resolvedParentAnchorID,
            section: s["section"] ?? "",
            orderKey: TaskFrontmatterYAML.emptyToNil(s["order"]) ?? "1000",
            status: s["status"].flatMap(TaskStatus.init(rawValue:)) ?? .todo,
            title: s["title"] ?? "",
            meta: meta,
            bodyMarkdown: String(data: split.bodyBytes, encoding: .utf8) ?? "",
            archivedFrom: TaskFrontmatterYAML.emptyToNil(s["archived_from"]),
            created: TaskFrontmatterYAML.emptyToNil(s["created"]) ?? TaskFrontmatterYAML.emptyToNil(s["created_at"]),
            updated: TaskFrontmatterYAML.emptyToNil(s["updated"]),
            lineEnding: lineEnding,
            rawFrontmatter: split.rawFrontmatter,
            extraFrontmatter: extras,
            projectID: resolvedProjectID,
            parentProjectID: resolvedParentProjectID,
            recordKind: recordKind
        )
    }

    /// Serializes a `TaskFileDocument` into canonical YAML Frontmatter (`task: Y` or `clip: Y`) + Markdown body.
    public static func serialize(_ doc: TaskFileDocument) -> Data {
        let eol = doc.lineEnding.rawValue
        let fm = TaskFrontmatterYAML.renderFrontmatter(doc, eol: eol)
        let combined = doc.bodyMarkdown.isEmpty ? fm : "\(fm)\(eol)\(doc.bodyMarkdown)"
        return Data(combined.utf8)
    }

    /// Applies a `TaskFilePatch` to raw UTF-8 bytes; when `newBodyMarkdown` is nil, body bytes are preserved verbatim.
    public static func applyPatch(_ patch: TaskFilePatch, to data: Data, filePath: String) throws -> Data {
        let current = try parse(data: data, filePath: filePath)
        let split = TaskFrontmatterYAML.splitFrontmatter(data: data)
        var custom = current.meta.customColumns
        for (k, v) in patch.customColumnUpdates {
            if let v, !v.isEmpty { custom[k] = v } else { custom.removeValue(forKey: k) }
        }
        let updatedManagement = patch.managementPatch.map { $0.applying(to: current.meta.management) }
            ?? current.meta.management
        let updatedMeta = InlineMeta(
            priority: patch.clearPriority ? nil : (patch.newPriority ?? current.meta.priority),
            tags: patch.newTags ?? current.meta.tags,
            isPrivate: patch.newIsPrivate ?? current.meta.isPrivate,
            due: patch.clearDue ? nil : (patch.newDue ?? current.meta.due),
            scheduled: patch.clearScheduled ? nil : (patch.newScheduled ?? current.meta.scheduled),
            done: patch.clearDone ? nil : (patch.newDone ?? current.meta.done),
            remind: patch.clearRemind ? nil : (patch.newRemind ?? current.meta.remind),
            estimatedMinutes: patch.clearEstimatedMinutes ? nil : (patch.newEstimatedMinutes ?? current.meta.estimatedMinutes),
            actualMinutes: patch.clearActualMinutes ? nil : (patch.newActualMinutes ?? current.meta.actualMinutes),
            recurrence: patch.clearRecurrence ? nil : (patch.newRecurrence ?? current.meta.recurrence),
            customColumns: custom,
            management: updatedManagement
        )
        let next = TaskFileDocument(
            anchorID: current.anchorID,
            filePath: current.filePath,
            projectPath: current.projectPath,
            parentAnchorID: patch.newParent ?? current.parentAnchorID,
            section: patch.newSection ?? current.section,
            orderKey: patch.newOrderKey ?? current.orderKey,
            status: patch.newStatus ?? current.status,
            title: patch.newTitle ?? current.title,
            meta: updatedMeta,
            bodyMarkdown: patch.newBodyMarkdown ?? "",
            archivedFrom: patch.clearArchivedFrom ? nil : (patch.newArchivedFrom ?? current.archivedFrom),
            created: current.created,
            updated: patch.newUpdated ?? current.updated,
            lineEnding: current.lineEnding,
            rawFrontmatter: current.rawFrontmatter,
            extraFrontmatter: current.extraFrontmatter,
            projectID: current.projectID,
            parentProjectID: current.parentProjectID,
            mountID: current.mountID,
            recordKind: current.recordKind
        )
        let eol = current.lineEnding.rawValue
        var out = Data(TaskFrontmatterYAML.renderFrontmatter(next, eol: eol).utf8)
        if let newBody = patch.newBodyMarkdown {
            if !newBody.isEmpty {
                out.append(contentsOf: eol.utf8)
                out.append(contentsOf: newBody.utf8)
            }
        } else {
            out.append(split.separatorBytes)
            out.append(split.bodyBytes)
        }
        return out
    }

    /// Losslessly heals missing `id` (and optionally missing `parent_id` key) on hand-written task/clip files.
    public static func healMissingMetadataIfNeeded(
        data: Data,
        filePath: String,
        defaultParentID: String? = nil,
        ensureParentIDKey: Bool = true,
        generator: CrockfordBase32Generator = CrockfordBase32Generator()
    ) throws -> (data: Data, document: TaskFileDocument, didHeal: Bool) {
        let split = TaskFrontmatterYAML.splitFrontmatter(data: data)
        let parsed = TaskFrontmatterYAML.parseYAMLMap(split.frontmatterBody)
        let existingID = TaskFrontmatterYAML.emptyToNil(parsed.scalars["id"]).flatMap(AnchorID.init(rawValue:))
        let generatedID = existingID == nil ? generator.generate().rawValue : nil
        let patched = try TaskFrontmatterYAML.patchMetadataLines(
            data: data,
            requireID: true,
            newID: generatedID,
            ensureParentIDKey: ensureParentIDKey,
            defaultParentID: defaultParentID,
            promoteToTask: false
        )
        let fallback = existingID ?? generatedID.flatMap(AnchorID.init(rawValue:))
        let doc = try parse(data: patched.data, filePath: filePath, fallbackAnchorID: fallback)
        return (patched.data, doc, patched.didChange)
    }

    /// Losslessly promotes a `clip: Y` Markdown file to `task: Y`, preserving all clip YAML fields and body bytes.
    public static func promoteClipToTask(
        data: Data,
        filePath: String,
        defaultParentID: String? = nil,
        generator: CrockfordBase32Generator = CrockfordBase32Generator()
    ) throws -> (data: Data, document: TaskFileDocument, didPromote: Bool) {
        let split = TaskFrontmatterYAML.splitFrontmatter(data: data)
        let parsed = TaskFrontmatterYAML.parseYAMLMap(split.frontmatterBody)
        let existingID = TaskFrontmatterYAML.emptyToNil(parsed.scalars["id"]).flatMap(AnchorID.init(rawValue:))
        let generatedID = existingID == nil ? generator.generate().rawValue : nil
        let patched = try TaskFrontmatterYAML.patchMetadataLines(
            data: data,
            requireID: true,
            newID: generatedID,
            ensureParentIDKey: true,
            defaultParentID: defaultParentID,
            promoteToTask: true
        )
        let fallback = existingID ?? generatedID.flatMap(AnchorID.init(rawValue:))
        let doc = try parse(data: patched.data, filePath: filePath, fallbackAnchorID: fallback)
        return (patched.data, doc, patched.didChange)
    }

    public static func inferProjectPath(fromFilePath filePath: String) -> String {
        let clean = filePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "\\", with: "/")
        guard let idx = clean.lastIndex(of: "/") else { return "" }
        return String(clean[..<idx])
    }

    static func parseYAMLMap(_ fm: String) -> (scalars: [String: String], tags: [String], custom: [String: String]) {
        TaskFrontmatterYAML.parseYAMLMap(fm)
    }

    static func yamlQuote(_ value: String) -> String {
        TaskFrontmatterYAML.yamlQuote(value)
    }
}
