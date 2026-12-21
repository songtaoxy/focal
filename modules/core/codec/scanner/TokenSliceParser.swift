import Foundation

/// Byte-accurate slice descriptor for a parsed task line.
public struct ParsedTaskLine: Sendable {
    public let indentSpaces: Int
    public let indentLevel: Int
    public let statusByteIndex: Int
    public let status: TaskStatus
    public let payloadStart: Int
    public let payloadEnd: Int
    public let anchorID: AnchorID
    public let anchorTokenStart: Int
    public let anchorTokenEnd: Int
    public let title: String
    public let meta: InlineMeta
}

/// Byte slice span for a single inline token inside a task line.
public struct ByteRange: Sendable, Equatable {
    public let start: Int
    public let end: Int

    @inlinable
    public init(start: Int, end: Int) { self.start = start; self.end = end }
}

/// Zero-regex, byte-level parser for Focal Markdown DSL v1.0 task and note lines.
public enum TokenSliceParser {
    /// Parses a task line directly and appends a zero-copy `TaskNode` into `tasks` without `Optional<TaskNode>` copying.
    @discardableResult
    static func appendDirectTaskNode(
        in buffer: UnsafeBufferPointer<UInt8>, span: UTF8LineSpan, sectionIndex: Int,
        rawSource: UTF8SourceBuffer, tasks: inout [TaskNode],
        parentStack: inout [(indentLevel: Int, taskIndex: Int)], cache: ParseScratchCache
    ) -> Bool {
        guard let base = buffer.baseAddress else { return false }
        let start = span.contentStart, end = span.contentEnd
        var pos = start
        while pos < end && base[pos] == 0x20 { pos += 1 }
        let indentSpaces = pos - start
        guard end - pos >= 5,
              base[pos] == 0x2D, base[pos + 1] == 0x20,
              base[pos + 2] == 0x5B, base[pos + 4] == 0x5D,
              let status = statusFromByte(base[pos + 3]) else { return false }

        var payloadStart = pos + 5
        if payloadStart < end {
            guard base[payloadStart] == 0x20 || base[payloadStart] == 0x09 else { return false }
            while payloadStart < end && (base[payloadStart] == 0x20 || base[payloadStart] == 0x09) { payloadStart += 1 }
        }
        guard let anchorRange = AnchorRelocator.extractTrailingAnchorRange(in: buffer, start: payloadStart, end: end) else {
            return false
        }
        let anchorID = AnchorID(validatedRawValue: UTF8LineScanner.decodeValidatedString(in: buffer, start: anchorRange.tokenStart + 1, end: anchorRange.tokenEnd))

        var bodyEnd = anchorRange.tokenStart
        while bodyEnd > payloadStart && (base[bodyEnd - 1] == 0x20 || base[bodyEnd - 1] == 0x09) { bodyEnd -= 1 }

        var priority: Priority?
        var tags: [String] = []
        var isPrivate = false
        var due: String?; var scheduled: String?; var done: String?; var remind: String?
        var estMinutes: Int?; var actMinutes: Int?; var recurrence: String?
        var customColumns: [String: String] = [:]
        var titleStart = -1, titleEnd = -1, titleNeedsBuffer = false
        var titleBytes: [UInt8] = []
        var cursor = payloadStart

        while cursor < bodyEnd {
            while cursor < bodyEnd && (base[cursor] == 0x20 || base[cursor] == 0x09) { cursor += 1 }
            guard cursor < bodyEnd else { break }

            if base[cursor] == 0x5B, let col = scanCustomColumn(in: buffer, start: cursor, limit: bodyEnd) {
                if customColumns.isEmpty {
                    customColumns = cache.singleColumn(buffer, col.key.start, col.key.end, col.value.start, col.value.end)
                } else {
                    customColumns[UTF8LineScanner.decodeValidatedString(in: buffer, start: col.key.start, end: col.key.end)] =
                        UTF8LineScanner.decodeValidatedString(in: buffer, start: col.value.start, end: col.value.end)
                }
                cursor = col.end; continue
            }

            var tokEnd = cursor
            while tokEnd < bodyEnd && base[tokEnd] != 0x20 && base[tokEnd] != 0x09 { tokEnd += 1 }
            let len = tokEnd - cursor
            var consumed = false

            switch base[cursor] {
            case 0x21 where len == 3 && base[cursor + 1] == 0x70:
                if let p = priorityFromByte(base[cursor + 2]) { priority = p; consumed = true }
            case 0x40 where len >= 2:
                if tags.isEmpty { tags = cache.singleTag(buffer, cursor, tokEnd) } else { tags.append(UTF8LineScanner.decodeValidatedString(in: buffer, start: cursor, end: tokEnd)) }
                if len == 6 && equalsLower6(buffer, cursor, 0x40, 0x6C, 0x6F, 0x63, 0x61, 0x6C) { isPrivate = true }
                consumed = true
            case 0x23 where len == 8 && isPrivateTag(buffer, cursor):
                tags.append(UTF8LineScanner.decodeValidatedString(in: buffer, start: cursor, end: tokEnd)); isPrivate = true; consumed = true
            case 0x64:
                if len > 4 && base[cursor + 1] == 0x75 && base[cursor + 2] == 0x65 && base[cursor + 3] == 0x3A {
                    due = cache.internShortString(buffer, cursor + 4, tokEnd); consumed = true
                } else if len > 5 && base[cursor + 1] == 0x6F && base[cursor + 2] == 0x6E && base[cursor + 3] == 0x65 && base[cursor + 4] == 0x3A {
                    done = cache.internShortString(buffer, cursor + 5, tokEnd); consumed = true
                }
            case 0x73 where len > 6 && base[cursor + 1] == 0x63 && base[cursor + 2] == 0x68 && base[cursor + 3] == 0x65 && base[cursor + 4] == 0x64 && base[cursor + 5] == 0x3A:
                scheduled = cache.internShortString(buffer, cursor + 6, tokEnd); consumed = true
            case 0x72:
                if len > 4 && base[cursor + 1] == 0x65 && base[cursor + 2] == 0x63 && base[cursor + 3] == 0x3A {
                    recurrence = cache.internShortString(buffer, cursor + 4, tokEnd); consumed = true
                } else if len > 7 && base[cursor + 1] == 0x65 && base[cursor + 2] == 0x6D && base[cursor + 3] == 0x69 && base[cursor + 4] == 0x6E && base[cursor + 5] == 0x64 && base[cursor + 6] == 0x3A {
                    remind = cache.internShortString(buffer, cursor + 7, tokEnd); consumed = true
                }
            case 0x65 where len > 4 && base[cursor + 1] == 0x73 && base[cursor + 2] == 0x74 && base[cursor + 3] == 0x3A:
                if let m = parseMinutes(in: buffer, start: cursor + 4, end: tokEnd) { estMinutes = m; consumed = true }
            case 0x61 where len > 4 && base[cursor + 1] == 0x63 && base[cursor + 2] == 0x74 && base[cursor + 3] == 0x3A:
                if let m = parseMinutes(in: buffer, start: cursor + 4, end: tokEnd) { actMinutes = m; consumed = true }
            default: break
            }

            if !consumed {
                if titleStart == -1 { titleStart = cursor; titleEnd = tokEnd }
                else if !titleNeedsBuffer && ((cursor == titleEnd + 1 && base[titleEnd] == 0x20) || isOnlyWhitespace(in: buffer, start: titleEnd, end: cursor)) { titleEnd = tokEnd }
                else {
                    if !titleNeedsBuffer { titleNeedsBuffer = true; titleBytes.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[titleStart..<titleEnd])) }
                    titleBytes.append(0x20); titleBytes.append(contentsOf: UnsafeBufferPointer(rebasing: buffer[cursor..<tokEnd]))
                }
            }
            cursor = tokEnd
        }

        let indentLevel = indentSpaces / 2
        let parentAnchorID: AnchorID?
        if indentLevel == 0 {
            parentStack.removeAll(keepingCapacity: true); parentAnchorID = nil
        } else {
            while let top = parentStack.last, top.indentLevel >= indentLevel { parentStack.removeLast() }
            parentAnchorID = parentStack.last.map { tasks[$0.taskIndex].anchorID }
        }
        parentStack.append((indentLevel: indentLevel, taskIndex: tasks.count))

        let text: TaskTextStorage
        if titleNeedsBuffer {
            text = .owned(OwnedTaskText(
                projectPath: rawSource.projectPath, section: rawSource.section(at: sectionIndex),
                title: String(decoding: titleBytes, as: UTF8.self), rawLine: rawSource.decodeString(start: start, end: end)
            ))
        } else {
            text = .makeSlice(
                source: rawSource, rawStart: start, rawEnd: end,
                titleStart: titleStart != -1 ? titleStart : start,
                titleEnd: titleStart != -1 ? titleEnd : start, sectionIdx: sectionIndex
            )
        }
        let meta = InlineMeta(
            priority: priority, tags: tags, isPrivate: isPrivate, due: due, scheduled: scheduled,
            done: done, remind: remind, estimatedMinutes: estMinutes, actualMinutes: actMinutes,
            recurrence: recurrence, customColumns: customColumns
        )
        tasks.append(TaskNode(
            anchorID: anchorID, lineNumber: span.lineNumber, indentLevel: indentLevel,
            parentAnchorID: parentAnchorID, status: status, notes: [], meta: meta, text: text
        ))
        return true
    }

    /// Parses a task line starting with optional spaces and `- [<state>]`.
    public static func parseTaskLine(in buffer: UnsafeBufferPointer<UInt8>, span: UTF8LineSpan) -> ParsedTaskLine? {
        let cache = ParseScratchCache()
        var stack: [(indentLevel: Int, taskIndex: Int)] = []
        var tmp: [TaskNode] = []
        let source = UTF8SourceBuffer(data: Data(buffer))
        guard appendDirectTaskNode(
            in: buffer, span: span, sectionIndex: 0, rawSource: source, tasks: &tmp, parentStack: &stack, cache: cache
        ), let node = tmp.first else { return nil }
        let start = span.contentStart, end = span.contentEnd
        var pos = start
        while pos < end && buffer[pos] == 0x20 { pos += 1 }
        var payloadStart = pos + 5
        while payloadStart < end && UTF8LineScanner.isASCIIWhitespace(buffer[payloadStart]) { payloadStart += 1 }
        guard let anchorRange = AnchorRelocator.extractTrailingAnchorRange(in: buffer, start: payloadStart, end: end) else {
            return nil
        }
        var bodyEnd = anchorRange.tokenStart
        while bodyEnd > payloadStart && UTF8LineScanner.isASCIIWhitespace(buffer[bodyEnd - 1]) { bodyEnd -= 1 }
        return ParsedTaskLine(
            indentSpaces: pos - start, indentLevel: node.indentLevel,
            statusByteIndex: pos + 3, status: node.status,
            payloadStart: payloadStart, payloadEnd: bodyEnd,
            anchorID: node.anchorID, anchorTokenStart: anchorRange.tokenStart, anchorTokenEnd: anchorRange.tokenEnd,
            title: node.title, meta: node.meta
        )
    }

    /// Parses an attached note line (`> ...`), returning nil for non-note lines.
    public static func parseNoteLine(in buffer: UnsafeBufferPointer<UInt8>, span: UTF8LineSpan) -> String? {
        var pos = span.contentStart
        let end = span.contentEnd
        while pos < end && UTF8LineScanner.isASCIIWhitespace(buffer[pos]) { pos += 1 }
        guard pos < end, buffer[pos] == 0x3E else { return nil }
        pos += 1
        if pos < end && buffer[pos] == 0x20 { pos += 1 }
        return UTF8LineScanner.decodeString(in: buffer, start: pos, end: end)
    }

    /// Scans a `[key:: value]` dynamic column token starting at `[`.
    public static func scanCustomColumn(in buffer: UnsafeBufferPointer<UInt8>, start: Int, limit: Int) -> (key: ByteRange, value: ByteRange, end: Int)? {
        guard let base = buffer.baseAddress, start < limit, base[start] == 0x5B else { return nil }
        var sepPos = -1, closePos = -1, i = start + 1
        while i < limit {
            let b = base[i]
            if b == 0x5D { closePos = i; break }
            if sepPos == -1 && b == 0x3A && i + 1 < limit && base[i + 1] == 0x3A { sepPos = i }
            i += 1
        }
        guard sepPos > start + 1, closePos > sepPos + 1 else { return nil }
        var ks = start + 1, ke = sepPos
        while ks < ke && (base[ks] == 0x20 || base[ks] == 0x09) { ks += 1 }
        while ke > ks && (base[ke - 1] == 0x20 || base[ke - 1] == 0x09) { ke -= 1 }
        var vs = sepPos + 2, ve = closePos
        while vs < ve && (base[vs] == 0x20 || base[vs] == 0x09) { vs += 1 }
        while ve > vs && (base[ve - 1] == 0x20 || base[ve - 1] == 0x09) { ve -= 1 }
        guard ks < ke else { return nil }
        return (ByteRange(start: ks, end: ke), ByteRange(start: vs, end: ve), closePos + 1)
    }

    @inlinable
    public static func statusFromByte(_ byte: UInt8) -> TaskStatus? {
        switch byte {
        case 0x20: return .todo; case 0x2D: return .doing; case 0x21: return .blocked
        case 0x78: return .done; case 0x7E: return .canceled; default: return nil
        }
    }

    @inlinable
    public static func statusByte(_ status: TaskStatus) -> UInt8 {
        switch status {
        case .todo: return 0x20; case .doing: return 0x2D; case .blocked: return 0x21
        case .done: return 0x78; case .canceled: return 0x7E
        }
    }

    @inlinable
    static func priorityFromByte(_ byte: UInt8) -> Priority? {
        switch byte {
        case 0x30: return .p0; case 0x31: return .p1; case 0x32: return .p2; case 0x33: return .p3
        default: return nil
        }
    }

    @inlinable
    static func isOnlyWhitespace(in buffer: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Bool {
        for i in start..<end where !UTF8LineScanner.isASCIIWhitespace(buffer[i]) { return false }
        return true
    }

    static func parseMinutes(in buffer: UnsafeBufferPointer<UInt8>, start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        var hi = end, multiplier = 1
        let last = buffer[end - 1]
        if last == 0x6D || last == 0x4D { hi -= 1 }
        else if last == 0x68 || last == 0x48 { hi -= 1; multiplier = 60 }
        guard start < hi else { return nil }
        var value = 0
        for i in start..<hi {
            let b = buffer[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            value = value * 10 + Int(b - 0x30)
        }
        return value * multiplier
    }

    @inline(__always)
    private static func isPrivateTag(_ b: UnsafeBufferPointer<UInt8>, _ s: Int) -> Bool {
        (b[s + 1] | 0x20) == 0x70 && (b[s + 2] | 0x20) == 0x72 && (b[s + 3] | 0x20) == 0x69 &&
        (b[s + 4] | 0x20) == 0x76 && (b[s + 5] | 0x20) == 0x61 && (b[s + 6] | 0x20) == 0x74 && (b[s + 7] | 0x20) == 0x65
    }

    @inline(__always)
    private static func equalsLower6(_ b: UnsafeBufferPointer<UInt8>, _ s: Int, _ c0: UInt8, _ c1: UInt8, _ c2: UInt8, _ c3: UInt8, _ c4: UInt8, _ c5: UInt8) -> Bool {
        b[s] == c0 && (b[s + 1] | 0x20) == c1 && (b[s + 2] | 0x20) == c2 &&
        (b[s + 3] | 0x20) == c3 && (b[s + 4] | 0x20) == c4 && (b[s + 5] | 0x20) == c5
    }
}
