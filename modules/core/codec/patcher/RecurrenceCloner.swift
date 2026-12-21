import Foundation

/// Errors emitted while cloning a completed recurring task line.
public enum RecurrenceCloneError: Error, Sendable, Equatable {
    case invalidUTF8
    case anchorNotFound(AnchorID)
    case missingRecurrenceRule(AnchorID)
    case invalidRecurrenceRule(AnchorID, String)
    case invalidCompletionDate(String)
    case anchorAllocationFailed
}

/// Output of completing a recurring task and inserting its next-cycle clone above it.
public struct RecurrenceCloneResult: Sendable, Equatable {
    public let patchedData: Data
    public let originalAnchorID: AnchorID
    public let clonedAnchorID: AnchorID
    public let rule: RecurrenceRule
    public let completionDate: String
    public let nextDue: String?
    public let nextDefer: String?
}

/// Zero-regex, line-level byte cloner for `rec:` tasks preserving CRLF and zero non-target byte diff.
public enum RecurrenceCloner {
    /// Completes `anchorID` (`[x]`, `done:<completionDate>`) and inserts a fresh open clone immediately above it.
    public static func cloneOnComplete(
        anchorID: AnchorID,
        completionDate: String,
        in utf8: Data,
        allocateAnchor: () -> AnchorID = { CrockfordBase32Generator().generate() }
    ) throws -> RecurrenceCloneResult {
        guard FocalCalendarDate(isoString: completionDate) != nil else {
            throw RecurrenceCloneError.invalidCompletionDate(completionDate)
        }
        return try utf8.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw RecurrenceCloneError.invalidUTF8 }

            let targetBytes = Array(anchorID.rawValue.utf8)
            var targetSpan: UTF8LineSpan?
            var existingAnchors: Set<AnchorID> = []
            var crlfCount = 0, lfCount = 0

            UTF8LineScanner.scanLines(in: buffer) { span in
                if span.lineEnd > span.contentEnd { if span.hasCRLF { crlfCount += 1 } else { lfCount += 1 } }
                guard let match = AnchorRelocator.extractTrailingAnchor(in: buffer, start: span.contentStart, end: span.contentEnd) else { return }
                existingAnchors.insert(match.anchorID)
                if targetSpan == nil && AnchorRelocator.matchesIDBytes(in: buffer, idStart: match.tokenStart + 1, target: targetBytes) {
                    targetSpan = span
                }
            }
            guard let span = targetSpan else { throw RecurrenceCloneError.anchorNotFound(anchorID) }

            let originalBytes = Array(UnsafeBufferPointer(rebasing: buffer[span.contentStart..<span.contentEnd]))
            guard let rawRule = extractTokenValue(prefix: "rec:", in: originalBytes) else {
                throw RecurrenceCloneError.missingRecurrenceRule(anchorID)
            }
            guard let rule = RecurrenceRule.parse(rawRule) else {
                throw RecurrenceCloneError.invalidRecurrenceRule(anchorID, rawRule)
            }

            let clonedAnchorID = try allocateUniqueAnchor(existing: existingAnchors, original: anchorID, allocate: allocateAnchor)
            let completedLine = try LineCSTPatcher.patchLine(
                bytes: buffer, span: span,
                patches: [TaskLinePatch(anchorID: anchorID, newStatus: .done, newDone: completionDate)]
            )
            let built = buildClonedLine(from: originalBytes, rule: rule, newAnchorID: clonedAnchorID)
            let lineEndingBytes: [UInt8] = span.lineEnd > span.contentEnd
                ? (span.hasCRLF ? [0x0D, 0x0A] : [0x0A])
                : ((crlfCount > 0 && crlfCount >= lfCount) ? [0x0D, 0x0A] : [0x0A])

            var output = Data()
            output.reserveCapacity(buffer.count + built.bytes.count + lineEndingBytes.count + abs(completedLine.count - originalBytes.count))
            if span.contentStart > 0 { output.append(buffer.baseAddress!, count: span.contentStart) }
            output.append(contentsOf: built.bytes)
            output.append(contentsOf: lineEndingBytes)
            output.append(contentsOf: completedLine)
            if span.contentEnd < buffer.count { output.append(buffer.baseAddress! + span.contentEnd, count: buffer.count - span.contentEnd) }

            return RecurrenceCloneResult(
                patchedData: output, originalAnchorID: anchorID, clonedAnchorID: clonedAnchorID,
                rule: rule, completionDate: completionDate, nextDue: built.nextDue, nextDefer: built.nextDefer
            )
        }
    }

    private static func allocateUniqueAnchor(existing: Set<AnchorID>, original: AnchorID, allocate: () -> AnchorID) throws -> AnchorID {
        for _ in 0..<64 {
            let candidate = allocate()
            if candidate != original && !existing.contains(candidate) { return candidate }
        }
        throw RecurrenceCloneError.anchorAllocationFailed
    }

    private static func buildClonedLine(
        from original: [UInt8], rule: RecurrenceRule, newAnchorID: AnchorID
    ) -> (bytes: [UInt8], nextDue: String?, nextDefer: String?) {
        var bytes = original
        var nextDue: String?, nextDefer: String?
        let baseDue = extractTokenValue(prefix: "due:", in: original).flatMap { FocalCalendarDate.splitDateAndSuffix($0)?.date }
        let nextDueDate = baseDue.map { rule.nextDate(from: $0) }
        let deferOffset = baseDue.flatMap { due in
            extractTokenValue(prefix: "defer:", in: original)
                .flatMap { FocalCalendarDate.splitDateAndSuffix($0)?.date }
                .map { due.daysUntil($0) }
        }

        bytes.withUnsafeBufferPointer { ptr in
            var pos = 0
            while pos < ptr.count && ptr[pos] == 0x20 { pos += 1 }
            if ptr.count - pos >= 5 && ptr[pos] == 0x2D && ptr[pos + 1] == 0x20 && ptr[pos + 2] == 0x5B && ptr[pos + 4] == 0x5D {
                bytes[pos + 3] = TokenSliceParser.statusByte(.todo)
            }
        }

        let edited: [UInt8] = bytes.withUnsafeBufferPointer { ptr in
            guard let anchor = AnchorRelocator.extractTrailingAnchorRange(in: ptr, start: 0, end: ptr.count) else { return bytes }
            var pos = 0
            while pos < anchor.tokenStart && ptr[pos] == 0x20 { pos += 1 }
            guard ptr.count - pos >= 5 else { return bytes }
            let payloadStart = min(anchor.tokenStart, pos + 5)

            var out: [UInt8] = []
            out.reserveCapacity(ptr.count + 16)
            out.append(contentsOf: ptr[0..<payloadStart])

            var cursor = payloadStart
            while cursor < anchor.tokenStart {
                let wsStart = cursor
                while cursor < anchor.tokenStart && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                if cursor >= anchor.tokenStart { break }
                let wsRange = wsStart..<cursor

                if ptr[cursor] == 0x5B, let col = TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: anchor.tokenStart) {
                    out.append(contentsOf: ptr[wsRange]); out.append(contentsOf: ptr[cursor..<col.end])
                    cursor = col.end; continue
                }
                var tokEnd = cursor
                while tokEnd < anchor.tokenStart && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }

                if UTF8LineScanner.hasPrefix(in: ptr, start: cursor, end: tokEnd, "done:") ||
                   UTF8LineScanner.hasPrefix(in: ptr, start: cursor, end: tokEnd, "act:") {
                    cursor = tokEnd; continue
                }
                out.append(contentsOf: ptr[wsRange])
                if let adv = advanceDateToken(in: ptr, start: cursor, end: tokEnd, prefix: "due:", rule: rule) {
                    nextDue = adv.value; out.append(contentsOf: adv.bytes)
                } else if let adv = advanceDeferToken(in: ptr, start: cursor, end: tokEnd, rule: rule, nextDueDate: nextDueDate, offsetFromDue: deferOffset) {
                    nextDefer = adv.value; out.append(contentsOf: adv.bytes)
                } else if let adv = advanceDateToken(in: ptr, start: cursor, end: tokEnd, prefix: "sched:", rule: rule) ??
                                    advanceDateToken(in: ptr, start: cursor, end: tokEnd, prefix: "remind:", rule: rule) {
                    out.append(contentsOf: adv.bytes)
                } else {
                    out.append(contentsOf: ptr[cursor..<tokEnd])
                }
                cursor = tokEnd
            }

            if let last = out.last, !UTF8LineScanner.isASCIIWhitespace(last) { out.append(0x20) }
            out.append(0x5E); out.append(contentsOf: newAnchorID.rawValue.utf8)
            if anchor.tokenEnd < ptr.count { out.append(contentsOf: ptr[anchor.tokenEnd..<ptr.count]) }
            return out
        }
        return (edited, nextDue, nextDefer)
    }

    private static func advanceDeferToken(
        in ptr: UnsafeBufferPointer<UInt8>, start: Int, end: Int,
        rule: RecurrenceRule, nextDueDate: FocalCalendarDate?, offsetFromDue: Int?
    ) -> (value: String, bytes: [UInt8])? {
        guard UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, "defer:"), end - start > 6 else { return nil }
        let raw = UTF8LineScanner.decodeValidatedString(in: ptr, start: start + 6, end: end)
        guard let parts = FocalCalendarDate.splitDateAndSuffix(raw) else { return nil }
        let targetDate = (nextDueDate != nil && offsetFromDue != nil) ? nextDueDate!.addingDays(offsetFromDue!) : rule.nextDate(from: parts.date)
        let nextValue = targetDate.isoString + parts.suffix
        var tokenBytes = Array(ptr[start..<(start + 6)]); tokenBytes.append(contentsOf: nextValue.utf8)
        return (nextValue, tokenBytes)
    }

    private static func advanceDateToken(
        in ptr: UnsafeBufferPointer<UInt8>, start: Int, end: Int, prefix: StaticString, rule: RecurrenceRule
    ) -> (value: String, bytes: [UInt8])? {
        guard UTF8LineScanner.hasPrefix(in: ptr, start: start, end: end, prefix) else { return nil }
        let pLen = prefix.utf8CodeUnitCount
        guard end - start > pLen else { return nil }
        let raw = UTF8LineScanner.decodeValidatedString(in: ptr, start: start + pLen, end: end)
        guard let nextValue = rule.nextDateString(from: raw) else { return nil }
        var tokenBytes = Array(ptr[start..<(start + pLen)]); tokenBytes.append(contentsOf: nextValue.utf8)
        return (nextValue, tokenBytes)
    }

    private static func extractTokenValue(prefix: StaticString, in line: [UInt8]) -> String? {
        line.withUnsafeBufferPointer { ptr in
            guard let anchor = AnchorRelocator.extractTrailingAnchorRange(in: ptr, start: 0, end: ptr.count) else { return nil }
            var cursor = 0
            while cursor < anchor.tokenStart {
                while cursor < anchor.tokenStart && UTF8LineScanner.isASCIIWhitespace(ptr[cursor]) { cursor += 1 }
                guard cursor < anchor.tokenStart else { break }
                if ptr[cursor] == 0x5B, let col = TokenSliceParser.scanCustomColumn(in: ptr, start: cursor, limit: anchor.tokenStart) {
                    cursor = col.end; continue
                }
                var tokEnd = cursor
                while tokEnd < anchor.tokenStart && !UTF8LineScanner.isASCIIWhitespace(ptr[tokEnd]) { tokEnd += 1 }
                if UTF8LineScanner.hasPrefix(in: ptr, start: cursor, end: tokEnd, prefix) {
                    let pLen = prefix.utf8CodeUnitCount
                    return tokEnd - cursor > pLen ? UTF8LineScanner.decodeValidatedString(in: ptr, start: cursor + pLen, end: tokEnd) : nil
                }
                cursor = tokEnd
            }
            return nil
        }
    }
}
