import Foundation

extension TaskFrontmatterYAML {
    /// Patches only targeted top-level metadata lines while preserving unknown keys and body bytes verbatim.
    static func patchMetadataLines(
        data: Data,
        requireID: Bool,
        newID: String?,
        ensureParentIDKey: Bool,
        defaultParentID: String?,
        promoteToTask: Bool,
        fallbackTitle: String? = nil
    ) throws -> (data: Data, didChange: Bool) {
        guard let text = String(data: data, encoding: .utf8) else { throw PathCCodecError.invalidUTF8 }
        let eol = text.contains("\r\n") ? "\r\n" : "\n"
        let split = splitFrontmatter(data: data)

        if split.rawFrontmatter.isEmpty {
            var headerLines: [String] = ["---"]
            if promoteToTask { headerLines.append("task: Y") }
            if requireID, let newID { headerLines.append("id: \(newID)") }
            if ensureParentIDKey {
                let p = defaultParentID.flatMap { $0.isEmpty ? nil : $0 } ?? ""
                headerLines.append("parent_id: \(p.isEmpty ? "\"\"" : yamlQuote(p))")
            }
            if let title = fallbackTitle, !title.isEmpty { headerLines.append("title: \(yamlQuote(title))") }
            headerLines.append("---")
            var out = Data((headerLines.joined(separator: eol) + eol).utf8)
            if !split.bodyBytes.isEmpty {
                out.append(contentsOf: eol.utf8)
                out.append(split.bodyBytes)
            }
            return (out, true)
        }

        var lines = split.frontmatterBody
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        if lines.last == "" { lines.removeLast() }

        var didChange = false
        var hasID = false
        var hasParentID = false
        var hasTask = false
        var clipIdx: Int?

        for i in lines.indices {
            let line = lines[i]
            if line.hasPrefix(" ") || line.hasPrefix("\t") || line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                continue
            }
            guard let cIdx = line.firstIndex(of: ":") else { continue }
            let key = line[..<cIdx].trimmingCharacters(in: .whitespaces)
            let val = unquote(String(line[line.index(after: cIdx)...]))
            if key == "id" {
                hasID = true
                if requireID, emptyToNil(val) == nil, let newID {
                    lines[i] = "id: \(newID)"
                    didChange = true
                }
            } else if key == "parent_id" {
                hasParentID = true
            } else if key == "task" {
                hasTask = true
                if promoteToTask, !isFlagY(val) {
                    lines[i] = "task: Y"
                    didChange = true
                }
            } else if key == "clip" {
                clipIdx = i
            }
        }

        if promoteToTask {
            if let idx = clipIdx {
                if hasTask { lines.remove(at: idx) } else { lines[idx] = "task: Y"; hasTask = true }
                didChange = true
            } else if !hasTask {
                lines.insert("task: Y", at: 0)
                didChange = true
            }
        }

        var insertAt = (lines.first.map { $0.hasPrefix("task:") || $0.hasPrefix("clip:") } == true) ? 1 : 0
        if requireID, !hasID, let newID {
            lines.insert("id: \(newID)", at: insertAt)
            insertAt += 1
            didChange = true
        }
        if ensureParentIDKey, !hasParentID {
            let p = defaultParentID.flatMap { $0.isEmpty ? nil : $0 } ?? ""
            let idIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("id:") })
            lines.insert("parent_id: \(p.isEmpty ? "\"\"" : yamlQuote(p))", at: idIdx.map { $0 + 1 } ?? insertAt)
            didChange = true
        }

        guard didChange else { return (data, false) }
        var out = Data((["---"] + lines + ["---"]).joined(separator: eol).utf8)
        out.append(contentsOf: eol.utf8)
        out.append(split.separatorBytes)
        out.append(split.bodyBytes)
        return (out, true)
    }
}
