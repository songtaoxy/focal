import Foundation

/// Single-line lossless CST byte patcher preserving indentation, line endings, comments, and anchors.
public enum LineCSTPatcher {
    /// Applies one or more patches targeting the same task line's content bytes (excluding `\r\n`/`\n`).
    public static func patchLine(
        bytes: UnsafeBufferPointer<UInt8>,
        span: UTF8LineSpan,
        patches: [TaskLinePatch]
    ) throws -> [UInt8] {
        var working = Array(UnsafeBufferPointer(rebasing: bytes[span.contentStart..<span.contentEnd]))
        for patch in patches {
            working = try applySinglePatch(patch, to: working)
        }
        if let anchorID = patches.first?.anchorID {
            try AnchorRelocator.validateAnchorPreservation(anchorID: anchorID, patchedLineBytes: working)
        }
        return working
    }

    private static func applySinglePatch(_ patch: TaskLinePatch, to line: [UInt8]) throws -> [UInt8] {
        var buf = line
        guard let initial = withParsedLine(buf, { _, p in
            p.anchorID == patch.anchorID ? (p.statusByteIndex, p.payloadStart) : nil
        }) else {
            throw CodecError.anchorRemovalForbidden(patch.anchorID)
        }

        if let newStatus = patch.newStatus {
            buf[initial.0] = TokenSliceParser.statusByte(newStatus)
        }
        if let newTitle = patch.newTitle {
            buf = replaceTitle(in: buf, payloadStart: initial.1, newTitle: newTitle.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if patch.clearPriority {
            buf = mutateToken(in: buf, replacement: nil, predicate: isPriorityToken)
        } else if let p = patch.newPriority {
            buf = mutateToken(in: buf, replacement: Array(p.dslToken.utf8), predicate: isPriorityToken)
        }
        if patch.clearDue {
            buf = mutateToken(in: buf, replacement: nil) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "due:") }
        } else if let d = patch.newDue {
            buf = mutateToken(in: buf, replacement: Array("due:\(d)".utf8)) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "due:") }
        }
        if patch.clearDone {
            buf = mutateToken(in: buf, replacement: nil) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "done:") }
        } else if let done = patch.newDone {
            buf = mutateToken(in: buf, replacement: Array("done:\(done)".utf8)) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "done:") }
        }
        if patch.clearEstimatedMinutes {
            buf = mutateToken(in: buf, replacement: nil) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "est:") }
        } else if let est = patch.newEstimatedMinutes {
            buf = mutateToken(in: buf, replacement: Array("est:\(est)m".utf8)) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "est:") }
        }
        if patch.clearActualMinutes {
            buf = mutateToken(in: buf, replacement: nil) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "act:") }
        } else if let act = patch.newActualMinutes {
            buf = mutateToken(in: buf, replacement: Array("act:\(act)m".utf8)) { UTF8LineScanner.hasPrefix(in: $0, start: $1, end: $2, "act:") }
        }
        if let tags = patch.newTags {
            buf = replaceTags(in: buf, tags: tags)
        }
        for key in patch.customColumnUpdates.keys.sorted() {
            buf = upsertCustomColumn(in: buf, key: key, value: patch.customColumnUpdates[key] ?? nil)
        }
        return buf
    }

    private static func replaceTags(in line: [UInt8], tags: [String]) -> [UInt8] {
        var buf = line
        while let range = findNextEditableTagRange(in: buf) {
            buf.replaceSubrange(range, with: [])
        }
        let normalized = tags.compactMap { raw -> String? in
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "-")
            guard !cleaned.isEmpty else { return nil }
            let prefixed = (cleaned.hasPrefix("@") || cleaned.hasPrefix("#")) ? cleaned : "@\(cleaned)"
            return InlineMeta.privacyMarkers.contains(prefixed.lowercased()) ? nil : prefixed
        }
        guard !normalized.isEmpty,
              let insertAt = withParsedLine(buf, { _, parsed in parsed.anchorTokenStart }) else {
            return buf
        }
        var seen = Set<String>()
        let unique = normalized.filter { seen.insert($0).inserted }
        var insertBytes = Array(unique.joined(separator: " ").utf8)
        insertBytes.append(0x20)
        buf.replaceSubrange(insertAt..<insertAt, with: insertBytes)
        return buf
    }

    private static func findNextEditableTagRange(in line: [UInt8]) -> Range<Int>? {
        withParsedLine(line) { ptr, parsed in
            let bodyEnd = trimRight(ptr, start: parsed.payloadStart, end: parsed.anchorTokenStart)
            var cursor = parsed.payloadStart
            while cursor < bodyEnd {
                while cursor < bodyEnd && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                guard cursor < bodyEnd else { break }
                if ptr[cursor] == 0x5B, let col = TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: bodyEnd) {
                    cursor = col.end; continue
                }
                var tokEnd = cursor
                while tokEnd < bodyEnd && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }
                if ptr[cursor] == 0x40 || ptr[cursor] == 0x23 {
                    let token = String(decoding: ptr[cursor..<tokEnd], as: UTF8.self)
                    if !InlineMeta.privacyMarkers.contains(token.lowercased()) {
                        var delEnd = tokEnd
                        while delEnd < parsed.anchorTokenStart && UTF8LineScanner.isASCIIWhitespace(ptr[delEnd]) { delEnd += 1 }
                        return cursor..<delEnd
                    }
                }
                cursor = tokEnd
            }
            return nil
        }
    }

    private static func withParsedLine<R>(
        _ line: [UInt8],
        _ body: (UnsafeBufferPointer<UInt8>, ParsedTaskLine) -> R?
    ) -> R? {
        line.withUnsafeBufferPointer { ptr in
            let span = UTF8LineSpan(contentStart: 0, contentEnd: ptr.count, lineEnd: ptr.count, hasCRLF: false, lineNumber: 1)
            guard let parsed = TokenSliceParser.parseTaskLine(in: ptr, span: span) else { return nil }
            return body(ptr, parsed)
        }
    }

    private static func isPriorityToken(_ ptr: UnsafeBufferPointer<UInt8>, _ s: Int, _ e: Int) -> Bool {
        e - s == 3 && ptr[s] == 0x21 && ptr[s + 1] == 0x70 && TokenSliceParser.priorityFromByte(ptr[s + 2]) != nil
    }

    private static func replaceTitle(in line: [UInt8], payloadStart: Int, newTitle: String) -> [UInt8] {
        var result = line
        guard let target = withParsedLine(line, { ptr, parsed -> Range<Int>? in
            let bodyEnd = trimRight(ptr, start: payloadStart, end: parsed.anchorTokenStart)
            var cursor = payloadStart
            var firstMeta = bodyEnd
            while cursor < bodyEnd {
                while cursor < bodyEnd && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                guard cursor < bodyEnd else { break }
                if ptr[cursor] == 0x5B, TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: bodyEnd) != nil {
                    firstMeta = cursor; break
                }
                var tokEnd = cursor
                while tokEnd < bodyEnd && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }
                if isMetadataToken(ptr, start: cursor, end: tokEnd) { firstMeta = cursor; break }
                cursor = tokEnd
            }
            return payloadStart..<trimRight(ptr, start: payloadStart, end: firstMeta)
        }) else { return line }
        result.replaceSubrange(target, with: newTitle.utf8)
        return result
    }

    private static func mutateToken(
        in line: [UInt8],
        replacement: [UInt8]?,
        predicate: (UnsafeBufferPointer<UInt8>, Int, Int) -> Bool
    ) -> [UInt8] {
        var result = line
        guard let edit = withParsedLine(line, { ptr, parsed -> (Range<Int>, [UInt8])? in
            let bodyEnd = trimRight(ptr, start: parsed.payloadStart, end: parsed.anchorTokenStart)
            var cursor = parsed.payloadStart
            while cursor < bodyEnd {
                while cursor < bodyEnd && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                guard cursor < bodyEnd else { break }
                if ptr[cursor] == 0x5B, let col = TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: bodyEnd) {
                    cursor = col.end; continue
                }
                var tokEnd = cursor
                while tokEnd < bodyEnd && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }
                if predicate(ptr, cursor, tokEnd) {
                    if let rep = replacement { return (cursor..<tokEnd, rep) }
                    var delEnd = tokEnd
                    while delEnd < parsed.anchorTokenStart && UTF8LineScanner.isASCIIWhitespace(ptr[delEnd]) { delEnd += 1 }
                    return (cursor..<delEnd, [])
                }
                cursor = tokEnd
            }
            guard var insertBytes = replacement else { return nil }
            insertBytes.append(0x20)
            return (parsed.anchorTokenStart..<parsed.anchorTokenStart, insertBytes)
        }) else { return line }
        result.replaceSubrange(edit.0, with: edit.1)
        return result
    }

    private static func upsertCustomColumn(in line: [UInt8], key: String, value: String?) -> [UInt8] {
        var result = line
        let keyBytes = Array(key.utf8)
        guard let edit = withParsedLine(line, { ptr, parsed -> (Range<Int>, [UInt8])? in
            let bodyEnd = trimRight(ptr, start: parsed.payloadStart, end: parsed.anchorTokenStart)
            var cursor = parsed.payloadStart
            while cursor < bodyEnd {
                while cursor < bodyEnd && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                guard cursor < bodyEnd else { break }
                if ptr[cursor] == 0x5B, let col = TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: bodyEnd) {
                    if col.key.end - col.key.start == keyBytes.count &&
                       zip(col.key.start..<col.key.end, keyBytes).allSatisfy({ ptr[$0] == $1 }) {
                        if let newValue = value { return (col.value.start..<col.value.end, Array(newValue.utf8)) }
                        var delEnd = col.end
                        while delEnd < parsed.anchorTokenStart && UTF8LineScanner.isASCIIWhitespace(ptr[delEnd]) { delEnd += 1 }
                        return (cursor..<delEnd, [])
                    }
                    cursor = col.end; continue
                }
                var tokEnd = cursor
                while tokEnd < bodyEnd && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }
                cursor = tokEnd
            }
            guard let newValue = value else { return nil }
            return (parsed.anchorTokenStart..<parsed.anchorTokenStart, Array("[\(key):: \(newValue)] ".utf8))
        }) else { return line }
        result.replaceSubrange(edit.0, with: edit.1)
        return result
    }

    private static func isMetadataToken(_ ptr: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Bool {
        if isPriorityToken(ptr, start, end) { return true }
        let b = ptr[start]
        if b == 0x40 || b == 0x23 { return true }
        return UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "due:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "sched:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "done:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "remind:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "est:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "act:") ||
               UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "rec:")
    }

    private static func trimRight(_ ptr: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Int {
        var hi = end
        while hi > start && UTF8LineScanner.isASCIIWhitespace(ptr[hi - 1]) { hi -= 1 }
        return hi
    }
}
