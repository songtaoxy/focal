import Foundation
import MTableKernel

/// Lossless row payload carrying mapped MTable cells plus unknown YAML frontmatter keys.
public struct FocalMappedRow: Sendable, Equatable {
    public let rowID: RowID
    public var rawCells: [ColumnID: String?]
    public var unknownFrontmatter: [String: String]

    public init(
        rowID: RowID,
        rawCells: [ColumnID: String?],
        unknownFrontmatter: [String: String] = [:]
    ) {
        self.rowID = rowID
        self.rawCells = rawCells
        self.unknownFrontmatter = unknownFrontmatter
    }

    public func cell(_ columnID: ColumnID) -> String? {
        rawCells[columnID] ?? nil
    }
}

/// Lossless bidirectional mapper between Focal YAML Frontmatter dictionaries and MTable task rows.
public enum FocalYAMLRowMapper {
    private static let scalarToColumn: [(yamlKey: String, columnID: ColumnID)] = [
        ("id", FocalMTableColumns.uid),
        ("code", FocalMTableColumns.code),
        ("type", FocalMTableColumns.taskType),
        ("subtype", FocalMTableColumns.subtype),
        ("title", FocalMTableColumns.title),
        ("parent_id", FocalMTableColumns.parentID),
        ("project_id", FocalMTableColumns.projectRef),
        ("milestone", FocalMTableColumns.milestone),
        ("section", FocalMTableColumns.section),
        ("status", FocalMTableColumns.status),
        ("priority", FocalMTableColumns.priority),
        ("progress", FocalMTableColumns.progress),
        ("progress_mode", FocalMTableColumns.progressMode),
        ("weight", FocalMTableColumns.weight),
        ("owner", FocalMTableColumns.owner),
        ("members", FocalMTableColumns.members),
        ("reporter", FocalMTableColumns.reporter),
        ("reviewer", FocalMTableColumns.reviewer),
        ("watchers", FocalMTableColumns.watchers),
        ("start", FocalMTableColumns.start),
        ("due", FocalMTableColumns.due),
        ("sched", FocalMTableColumns.sched),
        ("actual_start", FocalMTableColumns.actualStart),
        ("done", FocalMTableColumns.doneAt),
        ("remind", FocalMTableColumns.remind),
        ("rec", FocalMTableColumns.rec),
        ("est", FocalMTableColumns.estMin),
        ("act", FocalMTableColumns.actMin),
        ("rem", FocalMTableColumns.remMin),
        ("summary", FocalMTableColumns.summary),
        ("remark", FocalMTableColumns.remark),
        ("tags", FocalMTableColumns.tags),
        ("depends_on", FocalMTableColumns.dependsOn),
        ("risk", FocalMTableColumns.risk),
        ("blocked_reason", FocalMTableColumns.blockedReason),
        ("source", FocalMTableColumns.source),
        ("external_ref", FocalMTableColumns.externalRef),
        ("artifact_path", FocalMTableColumns.artifactPath),
        ("phone", FocalMTableColumns.phone),
        ("email", FocalMTableColumns.email),
        ("geo", FocalMTableColumns.geo),
        ("private", FocalMTableColumns.isPrivate)
    ]

    private static let listColumns: Set<ColumnID> = [
        FocalMTableColumns.members,
        FocalMTableColumns.tags,
        FocalMTableColumns.watchers,
        FocalMTableColumns.dependsOn
    ]

    private static let knownKeys: Set<String> = {
        var keys = Set(scalarToColumn.map(\.yamlKey))
        keys.insert("task")
        keys.insert("clip")
        keys.insert("parent")
        keys.insert("task_type")
        return keys
    }()

    /// Accepts both MTable `uniqueID` (`[<prefix>]<17-digit-UTC>-<NODE>-<SEQ3>`) and legacy 6-char Crockford Base32 ID.
    public static func isValidTaskID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if EntityAndPathFieldCodec.parseUniqueIDComponents(trimmed) != nil {
            return true
        }
        return isLegacyCrockfordID6(trimmed)
    }

    public static func isLegacyCrockfordID6(_ raw: String) -> Bool {
        let scalars = Array(raw.unicodeScalars)
        guard scalars.count == 6 else { return false }
        return scalars.allSatisfy { scalar in
            let v = scalar.value
            if v >= 0x30 && v <= 0x39 { return true }
            if v >= 0x61 && v <= 0x7A {
                return v != 0x69 && v != 0x6C && v != 0x6F && v != 0x75 // exclude i, l, o, u
            }
            return false
        }
    }

    /// Converts a YAML frontmatter dictionary into a typed MTable row while retaining all unknown keys.
    public static func yamlToRow(
        _ yaml: [String: String],
        sourceMarkdownPath: String? = nil,
        fallbackRowID: RowID? = nil
    ) -> FocalMappedRow {
        var cells: [ColumnID: String?] = [:]
        for pair in scalarToColumn {
            if let raw = yaml[pair.yamlKey] {
                cells[pair.columnID] = normalizeToCell(raw, for: pair.columnID)
            }
        }

        // Legacy `parent` alias maps into canonical `parent_id` when `parent_id` is absent or empty.
        if nonEmpty(cells[FocalMTableColumns.parentID] ?? nil) == nil, let legacyParent = nonEmpty(yaml["parent"]) {
            cells[FocalMTableColumns.parentID] = legacyParent
        }

        // Optional `task_type` alias maps into canonical `type` (`col_task_type`) when `type` is absent or empty.
        if nonEmpty(cells[FocalMTableColumns.taskType] ?? nil) == nil, let aliasType = nonEmpty(yaml["task_type"]) {
            cells[FocalMTableColumns.taskType] = aliasType
        }

        if let kind = resolveKind(taskFlag: yaml["task"], clipFlag: yaml["clip"]) {
            cells[FocalMTableColumns.kind] = kind
        }

        // `col_source_md` lives exclusively in `.mtable` and is never written back to YAML.
        if let mdPath = nonEmpty(sourceMarkdownPath) {
            cells[FocalMTableColumns.sourceMD] = EntityAndPathFieldCodec.normalizePath(mdPath)
        }

        var unknown: [String: String] = [:]
        for (key, value) in yaml where !knownKeys.contains(key) {
            unknown[key] = value
        }

        let resolvedUID = nonEmpty(cells[FocalMTableColumns.uid] ?? nil)
        let rowID: RowID
        if let fallbackRowID {
            rowID = fallbackRowID
        } else if let resolvedUID {
            rowID = RowID(resolvedUID)
        } else {
            rowID = RowID()
        }

        return FocalMappedRow(rowID: rowID, rawCells: cells, unknownFrontmatter: unknown)
    }

    /// Converts an MTable row back into a YAML dictionary, preserving unknown keys and omitting `col_source_md`.
    public static func rowToYAML(
        _ row: FocalMappedRow,
        includeEmptyOptionals: Bool = false
    ) -> [String: String] {
        var out = row.unknownFrontmatter

        if let kind = nonEmpty(row.cell(FocalMTableColumns.kind)) {
            switch kind {
            case "task+clip":
                out["task"] = "Y"
                out["clip"] = "Y"
            case "clip":
                out["clip"] = "Y"
            default:
                out["task"] = "Y"
            }
        }

        for pair in scalarToColumn {
            let value = row.cell(pair.columnID)
            if let formatted = normalizeToYAML(value, for: pair.columnID) {
                out[pair.yamlKey] = formatted
            } else if includeEmptyOptionals, value != nil {
                out[pair.yamlKey] = ""
            }
        }

        return out
    }

    /// Incrementally patches an existing YAML dictionary with mapped row fields without dropping unknown keys.
    public static func mergeIntoYAMLDictionary(
        existing: [String: String],
        row: FocalMappedRow
    ) -> [String: String] {
        var merged = existing
        merged.removeValue(forKey: "parent")
        merged.removeValue(forKey: "task_type")
        merged.removeValue(forKey: "task")
        merged.removeValue(forKey: "clip")

        let mapped = rowToYAML(row, includeEmptyOptionals: false)
        for pair in scalarToColumn {
            if let nextVal = mapped[pair.yamlKey] {
                merged[pair.yamlKey] = nextVal
            } else if row.rawCells.keys.contains(pair.columnID) {
                merged.removeValue(forKey: pair.yamlKey)
            }
        }
        for flag in ["task", "clip"] {
            if let nextFlag = mapped[flag] {
                merged[flag] = nextFlag
            }
        }
        for (k, v) in row.unknownFrontmatter where !knownKeys.contains(k) {
            merged[k] = v
        }
        return merged
    }

    // MARK: - Normalization Helpers

    private static func normalizeToCell(_ raw: String, for columnID: ColumnID) -> String? {
        guard let trimmed = nonEmpty(raw) else { return nil }
        switch columnID {
        case FocalMTableColumns.progress:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, min(100, num)))
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin, FocalMTableColumns.remMin:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, num))
        case let id where listColumns.contains(id):
            let tokens = parseListTokens(trimmed)
            return tokens.isEmpty ? nil : tokens.joined(separator: ", ")
        case FocalMTableColumns.weight:
            guard let num = Double(trimmed), num.isFinite else { return trimmed }
            if num == num.rounded(), abs(num) < 1e12 {
                return String(Int64(num))
            }
            return String(num)
        case FocalMTableColumns.isPrivate:
            return parseBoolString(trimmed) ? "true" : "false"
        case FocalMTableColumns.artifactPath:
            return trimmed.hasPrefix("{") ? trimmed : EntityAndPathFieldCodec.normalizePath(trimmed)
        default:
            return trimmed
        }
    }

    private static func normalizeToYAML(_ raw: String?, for columnID: ColumnID) -> String? {
        guard let trimmed = nonEmpty(raw) else { return nil }
        switch columnID {
        case FocalMTableColumns.isPrivate:
            return parseBoolString(trimmed) ? "true" : "false"
        case FocalMTableColumns.progress:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, min(100, num)))
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin, FocalMTableColumns.remMin:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, num))
        case let id where listColumns.contains(id):
            let tokens = parseListTokens(trimmed)
            return tokens.isEmpty ? nil : "[\(tokens.joined(separator: ", "))]"
        default:
            return trimmed
        }
    }

    private static func resolveKind(taskFlag: String?, clipFlag: String?) -> String? {
        let isTask = isFlagY(taskFlag)
        let isClip = isFlagY(clipFlag)
        if isTask && isClip { return "task+clip" }
        if isClip { return "clip" }
        if isTask { return "task" }
        return nil
    }

    private static func isFlagY(_ value: String?) -> Bool {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "y"
    }

    private static func parseBoolString(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "true" || lower == "yes" || lower == "1"
    }

    private static func parseListTokens(_ raw: String) -> [String] {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("[") && body.hasSuffix("]") && body.count >= 2 {
            body = String(body.dropFirst().dropLast())
        }
        var seen = Set<String>()
        var tokens: [String] = []
        for part in body.split(separator: ",") {
            var token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.count >= 2,
               ((token.hasPrefix("\"") && token.hasSuffix("\"")) || (token.hasPrefix("'") && token.hasSuffix("'"))) {
                token = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !token.isEmpty, seen.insert(token).inserted else { continue }
            tokens.append(token)
        }
        return tokens
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "null" || trimmed == "~") ? nil : trimmed
    }
}
