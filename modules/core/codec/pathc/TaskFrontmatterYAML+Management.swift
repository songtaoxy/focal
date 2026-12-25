import Foundation

extension TaskFrontmatterYAML {
    struct ParsedYAMLMap: Sendable {
        let scalars: [String: String]
        let lists: [String: [String]]
        let custom: [String: String]
        let presentKeys: Set<String>

        var tags: [String] { lists["tags"] ?? [] }

        func list(for key: String) -> [String] {
            if let items = lists[key] { return items }
            if let single = emptyToNil(scalars[key]) { return [single] }
            return []
        }
    }

    static let listKeys: Set<String> = [
        "tags", "members", "depends_on", "reviewer", "watchers", "sections", "custom_columns",
    ]

    static let taskManagementKnownKeys: Set<String> = [
        "schema_v", "code", "type", "subtype", "progress", "progress_mode", "weight",
        "start", "actual_start", "rem", "owner", "members", "reporter", "reviewer",
        "watchers", "milestone", "summary", "remark", "depends_on", "blocked_reason",
        "risk", "source", "external_ref",
    ]

    static let projectManagementKnownKeys: Set<String> = [
        "schema_v", "code", "type", "subtype", "priority", "tags", "owner", "members",
        "sponsor", "start", "due", "done", "budget_est", "weight", "progress",
        "progress_mode", "summary", "remark", "risk", "sections", "task_code_prefix",
        "private", "created", "updated", "custom",
    ]

    static func parseYAMLMapV2(_ fm: String) -> ParsedYAMLMap {
        var scalars: [String: String] = [:]
        var lists: [String: [String]] = [:]
        var custom: [String: String] = [:]
        var presentKeys: Set<String> = []
        var sectionMode: String?

        for raw in fm.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.hasPrefix("  ") || line.hasPrefix("\t") {
                if sectionMode == "custom", let cIdx = trimmed.firstIndex(of: ":") {
                    let k = trimmed[..<cIdx].trimmingCharacters(in: .whitespaces)
                    let v = unquote(stripInlineComment(String(trimmed[trimmed.index(after: cIdx)...])))
                    if !k.isEmpty { custom[k] = v }
                } else if let listKey = sectionMode, trimmed.hasPrefix("- ") {
                    let item = unquote(stripInlineComment(String(trimmed.dropFirst(2))))
                    if !item.isEmpty { lists[listKey, default: []].append(item) }
                }
                continue
            }
            sectionMode = nil
            guard let cIdx = line.firstIndex(of: ":") else { continue }
            let k = line[..<cIdx].trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            presentKeys.insert(k)
            let rawVal = stripInlineComment(String(line[line.index(after: cIdx)...]))
                .trimmingCharacters(in: .whitespaces)

            if listKeys.contains(k) {
                if rawVal.isEmpty {
                    sectionMode = k
                    if lists[k] == nil { lists[k] = [] }
                } else if rawVal.hasPrefix("[") && rawVal.hasSuffix("]") {
                    lists[k] = splitInlineList(rawVal)
                } else {
                    let single = unquote(rawVal)
                    lists[k] = (emptyToNil(single) == nil) ? [] : [single]
                }
            } else if k == "custom" {
                if rawVal.isEmpty { sectionMode = "custom" }
            } else {
                scalars[k] = unquote(rawVal)
            }
        }
        return ParsedYAMLMap(scalars: scalars, lists: lists, custom: custom, presentKeys: presentKeys)
    }

    static func parseTaskManagement(_ map: ParsedYAMLMap) -> TaskManagementMeta? {
        let s = map.scalars
        let mg = TaskManagementMeta(
            code: emptyToNil(s["code"]),
            type: emptyToNil(s["type"]).flatMap(TaskKindType.init(rawValue:)),
            subtype: emptyToNil(s["subtype"]),
            progress: emptyToNil(s["progress"]).flatMap(Int.init),
            progressMode: emptyToNil(s["progress_mode"]).flatMap(ProgressMode.init(rawValue:)),
            weight: emptyToNil(s["weight"]).flatMap(Double.init),
            start: emptyToNil(s["start"]),
            actualStart: emptyToNil(s["actual_start"]),
            remainingMinutes: emptyToNil(s["rem"]).flatMap(Int.init),
            owner: emptyToNil(s["owner"]),
            members: map.list(for: "members"),
            reporter: emptyToNil(s["reporter"]),
            reviewer: map.list(for: "reviewer"),
            watchers: map.list(for: "watchers"),
            milestone: emptyToNil(s["milestone"]),
            summary: emptyToNil(s["summary"]),
            remark: emptyToNil(s["remark"]),
            dependsOn: map.list(for: "depends_on").compactMap(AnchorID.init(rawValue:)),
            blockedReason: emptyToNil(s["blocked_reason"]),
            risk: emptyToNil(s["risk"]).flatMap(RiskLevel.init(rawValue:)),
            source: emptyToNil(s["source"]),
            externalRef: emptyToNil(s["external_ref"]),
            schemaVersion: emptyToNil(s["schema_v"]).flatMap(Int.init)
        )
        return mg.isEmpty ? nil : mg
    }

    static func appendTaskManagementLines(_ mg: TaskManagementMeta?, into lines: inout [String]) {
        guard let mg else { return }
        if let v = mg.milestone { lines.append("milestone: \(yamlQuote(v))") }
        if let v = mg.type { lines.append("type: \(v.rawValue)") }
        if let v = mg.subtype { lines.append("subtype: \(yamlQuote(v))") }
        if let v = mg.progress { lines.append("progress: \(v)") }
        if let v = mg.progressMode { lines.append("progress_mode: \(v.rawValue)") }
        if let v = mg.weight { lines.append("weight: \(formatNumber(v))") }
        if let v = mg.start { lines.append("start: \(v)") }
        if let v = mg.actualStart { lines.append("actual_start: \(v)") }
        if let v = mg.remainingMinutes { lines.append("rem: \(v)") }
        if let v = mg.owner { lines.append("owner: \(yamlQuote(v))") }
        appendList("members", mg.members, into: &lines)
        if let v = mg.reporter { lines.append("reporter: \(yamlQuote(v))") }
        appendList("reviewer", mg.reviewer, into: &lines)
        appendList("watchers", mg.watchers, into: &lines)
        if let v = mg.summary { lines.append("summary: \(yamlQuote(v))") }
        if let v = mg.remark { lines.append("remark: \(yamlQuote(v))") }
        appendList("depends_on", mg.dependsOn.map(\.rawValue), into: &lines)
        if let v = mg.blockedReason { lines.append("blocked_reason: \(yamlQuote(v))") }
        if let v = mg.risk { lines.append("risk: \(v.rawValue)") }
        if let v = mg.source { lines.append("source: \(yamlQuote(v))") }
        if let v = mg.externalRef { lines.append("external_ref: \(yamlQuote(v))") }
    }

    static func parseProjectManagement(_ map: ParsedYAMLMap) -> ProjectManagementMeta? {
        let s = map.scalars
        let mg = ProjectManagementMeta(
            schemaVersion: emptyToNil(s["schema_v"]).flatMap(Int.init),
            code: emptyToNil(s["code"]),
            type: emptyToNil(s["type"]),
            subtype: emptyToNil(s["subtype"]),
            priority: emptyToNil(s["priority"]).flatMap { Priority(rawValue: $0.lowercased()) },
            tags: map.list(for: "tags"),
            owner: emptyToNil(s["owner"]),
            members: map.list(for: "members"),
            sponsor: emptyToNil(s["sponsor"]),
            start: emptyToNil(s["start"]),
            due: emptyToNil(s["due"]),
            done: emptyToNil(s["done"]),
            budgetEstMinutes: emptyToNil(s["budget_est"]).flatMap(Int.init),
            weight: emptyToNil(s["weight"]).flatMap(Double.init),
            progress: emptyToNil(s["progress"]).flatMap(Int.init),
            progressMode: emptyToNil(s["progress_mode"]).flatMap(ProgressMode.init(rawValue:)),
            summary: emptyToNil(s["summary"]),
            remark: emptyToNil(s["remark"]),
            risk: emptyToNil(s["risk"]).flatMap(RiskLevel.init(rawValue:)),
            sections: map.list(for: "sections"),
            taskCodePrefix: emptyToNil(s["task_code_prefix"]),
            isPrivate: parseBool(s["private"]),
            created: emptyToNil(s["created"]),
            updated: emptyToNil(s["updated"]),
            custom: map.custom
        )
        return mg.isEmpty ? nil : mg
    }

    static func appendProjectManagementLines(_ mg: ProjectManagementMeta?, into lines: inout [String]) {
        guard let mg else { return }
        if let v = mg.type { lines.append("type: \(yamlQuote(v))") }
        if let v = mg.subtype { lines.append("subtype: \(yamlQuote(v))") }
        if let v = mg.priority { lines.append("priority: \(v.rawValue)") }
        appendList("tags", mg.tags, into: &lines)
        if mg.isPrivate { lines.append("private: true") }
        if let v = mg.owner { lines.append("owner: \(yamlQuote(v))") }
        appendList("members", mg.members, into: &lines)
        if let v = mg.sponsor { lines.append("sponsor: \(yamlQuote(v))") }
        if let v = mg.start { lines.append("start: \(v)") }
        if let v = mg.due { lines.append("due: \(v)") }
        if let v = mg.done { lines.append("done: \(v)") }
        if let v = mg.budgetEstMinutes { lines.append("budget_est: \(v)") }
        if let v = mg.weight { lines.append("weight: \(formatNumber(v))") }
        if let v = mg.progress { lines.append("progress: \(v)") }
        if let v = mg.progressMode { lines.append("progress_mode: \(v.rawValue)") }
        if let v = mg.summary { lines.append("summary: \(yamlQuote(v))") }
        if let v = mg.remark { lines.append("remark: \(yamlQuote(v))") }
        if let v = mg.risk { lines.append("risk: \(v.rawValue)") }
        appendList("sections", mg.sections, into: &lines)
        if let v = mg.taskCodePrefix { lines.append("task_code_prefix: \(yamlQuote(v))") }
        if let v = mg.created { lines.append("created: \(v)") }
        if let v = mg.updated { lines.append("updated: \(v)") }
    }

    static func appendList(_ key: String, _ items: [String], into lines: inout [String]) {
        guard !items.isEmpty else { return }
        lines.append("\(key): [\(items.map(yamlQuote).joined(separator: ", "))]")
    }

    static func splitInlineList(_ raw: String) -> [String] {
        let inner = raw.dropFirst().dropLast()
        if inner.trimmingCharacters(in: .whitespaces).isEmpty { return [] }
        var items: [String] = []
        var buf = ""
        var quote: Character?
        var escaped = false
        for ch in inner {
            if escaped { buf.append(ch); escaped = false; continue }
            if quote == "\"" && ch == "\\" { buf.append(ch); escaped = true; continue }
            if let q = quote {
                buf.append(ch)
                if ch == q { quote = nil }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; buf.append(ch); continue }
            if ch == "," {
                let item = unquote(buf)
                if !item.isEmpty { items.append(item) }
                buf = ""
                continue
            }
            buf.append(ch)
        }
        let tail = unquote(buf)
        if !tail.isEmpty { items.append(tail) }
        return items
    }

    static func stripInlineComment(_ raw: String) -> String {
        var quote: Character?
        var escaped = false
        var prev: Character?
        for (idx, ch) in zip(raw.indices, raw) {
            if escaped { escaped = false; prev = ch; continue }
            if quote == "\"" && ch == "\\" { escaped = true; prev = ch; continue }
            if let q = quote {
                if ch == q { quote = nil }
                prev = ch
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; prev = ch; continue }
            if ch == "#" && (prev == nil || prev == " " || prev == "\t") {
                return String(raw[..<idx]).trimmingCharacters(in: .whitespaces)
            }
            prev = ch
        }
        return raw
    }

    static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < 1e12 {
            return String(Int(value))
        }
        return String(value)
    }
}
