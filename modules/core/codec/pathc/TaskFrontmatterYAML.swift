import Foundation

/// Byte-accurate YAML Frontmatter splitting, map parsing, rendering, and lossless metadata patching.
enum TaskFrontmatterYAML {
    struct FrontmatterSplit {
        let frontmatterBody: String
        let rawFrontmatter: String
        let separatorBytes: Data
        let bodyBytes: Data
    }

    static func splitFrontmatter(data: Data) -> FrontmatterSplit {
        let bytes = Array(data)
        let n = bytes.count
        guard n >= 4, bytes[0] == 0x2D, bytes[1] == 0x2D, bytes[2] == 0x2D,
              (bytes[3] == 0x0A || (n >= 5 && bytes[3] == 0x0D && bytes[4] == 0x0A)) else {
            return FrontmatterSplit(frontmatterBody: "", rawFrontmatter: "", separatorBytes: Data(), bodyBytes: data)
        }
        let openEnd = bytes[3] == 0x0D ? 5 : 4
        var cursor = openEnd
        while cursor < n {
            var lineEnd = cursor
            while lineEnd < n && bytes[lineEnd] != 0x0A { lineEnd += 1 }
            let contentEnd = (lineEnd > cursor && bytes[lineEnd - 1] == 0x0D) ? lineEnd - 1 : lineEnd
            if contentEnd - cursor == 3 && bytes[cursor] == 0x2D && bytes[cursor + 1] == 0x2D && bytes[cursor + 2] == 0x2D {
                let fmBody = String(decoding: bytes[openEnd..<cursor], as: UTF8.self)
                let afterClose = min(n, lineEnd + 1)
                let rawFM = String(decoding: bytes[0..<afterClose], as: UTF8.self)
                var sepEnd = afterClose
                if sepEnd < n && bytes[sepEnd] == 0x0D && sepEnd + 1 < n && bytes[sepEnd + 1] == 0x0A {
                    sepEnd += 2
                } else if sepEnd < n && bytes[sepEnd] == 0x0A {
                    sepEnd += 1
                }
                return FrontmatterSplit(
                    frontmatterBody: fmBody,
                    rawFrontmatter: rawFM,
                    separatorBytes: Data(bytes[afterClose..<sepEnd]),
                    bodyBytes: Data(bytes[sepEnd..<n])
                )
            }
            cursor = lineEnd + 1
        }
        return FrontmatterSplit(frontmatterBody: "", rawFrontmatter: "", separatorBytes: Data(), bodyBytes: data)
    }

    static func parseYAMLMap(_ fm: String) -> (scalars: [String: String], tags: [String], custom: [String: String]) {
        var scalars: [String: String] = [:]
        var tags: [String] = []
        var custom: [String: String] = [:]
        var sectionMode: String?
        for raw in fm.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.hasPrefix("  ") || line.hasPrefix("\t") {
                if sectionMode == "tags", trimmed.hasPrefix("- ") {
                    tags.append(unquote(String(trimmed.dropFirst(2))))
                } else if sectionMode == "custom", let cIdx = trimmed.firstIndex(of: ":") {
                    let k = trimmed[..<cIdx].trimmingCharacters(in: .whitespaces)
                    let v = unquote(String(trimmed[trimmed.index(after: cIdx)...]))
                    if !k.isEmpty { custom[k] = v }
                }
                continue
            }
            sectionMode = nil
            guard let cIdx = line.firstIndex(of: ":") else { continue }
            let k = line[..<cIdx].trimmingCharacters(in: .whitespaces)
            let rawVal = line[line.index(after: cIdx)...].trimmingCharacters(in: .whitespaces)
            if k == "tags" {
                if rawVal.isEmpty { sectionMode = "tags" }
                else if rawVal.hasPrefix("[") && rawVal.hasSuffix("]") {
                    tags = rawVal.dropFirst().dropLast().split(separator: ",")
                        .map { unquote(String($0)) }.filter { !$0.isEmpty }
                } else {
                    tags = [unquote(rawVal)]
                }
            } else if k == "custom" {
                if rawVal.isEmpty { sectionMode = "custom" }
            } else {
                scalars[k] = unquote(rawVal)
            }
        }
        return (scalars, tags, custom)
    }

    static func renderFrontmatter(_ doc: TaskFileDocument, eol: String) -> String {
        let kindLine = doc.recordKind == .clip ? "clip: Y" : "task: Y"
        let parentProject = doc.parentProjectID.flatMap { $0.isEmpty ? nil : $0 } ?? ""
        var lines: [String] = [
            "---",
            kindLine,
            "id: \(doc.anchorID.rawValue)",
            "parent_id: \(parentProject.isEmpty ? "\"\"" : yamlQuote(parentProject))",
            "title: \(yamlQuote(doc.title))",
            "status: \(doc.status.rawValue)",
        ]
        if let parent = doc.parentAnchorID { lines.append("parent: \(parent.rawValue)") }
        if !doc.section.isEmpty { lines.append("section: \(yamlQuote(doc.section))") }
        lines.append("order: \(doc.orderKey)")
        if let prio = doc.meta.priority { lines.append("priority: \(prio.rawValue)") }
        if !doc.meta.tags.isEmpty {
            lines.append("tags: [\(doc.meta.tags.map(yamlQuote).joined(separator: ", "))]")
        }
        if doc.meta.isPrivate { lines.append("private: true") }
        if let due = doc.meta.due { lines.append("due: \(due)") }
        if let sched = doc.meta.scheduled { lines.append("sched: \(sched)") }
        if let done = doc.meta.done { lines.append("done: \(done)") }
        if let remind = doc.meta.remind { lines.append("remind: \(yamlQuote(remind))") }
        if let est = doc.meta.estimatedMinutes { lines.append("est: \(est)") }
        if let act = doc.meta.actualMinutes { lines.append("act: \(act)") }
        if let rec = doc.meta.recurrence { lines.append("rec: \(yamlQuote(rec))") }
        if !doc.meta.customColumns.isEmpty {
            lines.append("custom:")
            for k in doc.meta.customColumns.keys.sorted() {
                if let v = doc.meta.customColumns[k] { lines.append("  \(k): \(yamlQuote(v))") }
            }
        }
        if let archivedFrom = doc.archivedFrom { lines.append("archived_from: \(yamlQuote(archivedFrom))") }
        if let created = doc.created { lines.append("created: \(created)") }
        if let updated = doc.updated { lines.append("updated: \(updated)") }
        for k in doc.extraFrontmatter.keys.sorted() {
            if let v = doc.extraFrontmatter[k] { lines.append("\(k): \(yamlQuote(v))") }
        }
        lines.append("---")
        return lines.joined(separator: eol) + eol
    }

    static func yamlQuote(_ value: String) -> String {
        if value.isEmpty { return "\"\"" }
        let needsQuote = value.contains(":") || value.contains("#") || value.contains("\"")
            || value.contains("[") || value.contains("]") || value.contains(",")
            || value.hasPrefix(" ") || value.hasSuffix(" ") || value.hasPrefix("-")
        guard needsQuote else { return value }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func unquote(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") {
            return String(s.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        if s.count >= 2 && s.hasPrefix("'") && s.hasSuffix("'") {
            return String(s.dropFirst().dropLast())
        }
        return s
    }

    static func emptyToNil(_ value: String?) -> String? {
        guard let value else { return nil }
        let t = value.trimmingCharacters(in: .whitespaces)
        return (t.isEmpty || t == "null" || t == "~") ? nil : t
    }

    static func parseBool(_ value: String?) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return value == "true" || value == "yes" || value == "1"
    }

    static func isFlagY(_ value: String?) -> Bool {
        guard let cleaned = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
        return cleaned == "y"
    }
}
