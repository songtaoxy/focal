import Foundation

/// Byte-exact helpers for formatting, appending, removing, and restoring single Markdown task lines.
public enum TaskDocumentMutator {
    /// Result of appending a newly formatted task line to a UTF-8 document.
    public struct AppendResult: Sendable, Equatable {
        public let updatedDocument: Data
        public let insertedBytes: Data
        public let byteOffset: Int
        public let lineNumber: Int

        public init(updatedDocument: Data, insertedBytes: Data, byteOffset: Int, lineNumber: Int) {
            self.updatedDocument = updatedDocument
            self.insertedBytes = insertedBytes
            self.byteOffset = byteOffset
            self.lineNumber = lineNumber
        }
    }

    /// Result of removing a single task line located by its trailing `AnchorID`.
    public struct RemovalResult: Sendable, Equatable {
        public let updatedDocument: Data
        public let removedBytes: Data
        public let byteOffset: Int
        public let lineNumber: Int

        public init(updatedDocument: Data, removedBytes: Data, byteOffset: Int, lineNumber: Int) {
            self.updatedDocument = updatedDocument
            self.removedBytes = removedBytes
            self.byteOffset = byteOffset
            self.lineNumber = lineNumber
        }
    }

    /// Formats a canonical single-line task matching CHARTER.md §4 with a trailing `^anchorID`.
    public static func formatTaskLine(
        status: TaskStatus = .todo,
        title: String,
        priority: Priority? = nil,
        due: String? = nil,
        estimatedMinutes: Int? = nil,
        actualMinutes: Int? = nil,
        tags: [String] = [],
        customColumns: [String: String] = [:],
        anchorID: AnchorID
    ) -> String {
        let safeTitle = title
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = ["- \(status.dslToken)", safeTitle]
        if let priority {
            parts.append(priority.dslToken)
        }
        if let due = due?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
            parts.append("due:\(due)")
        }
        if let est = estimatedMinutes, est >= 0 {
            parts.append("est:\(est)m")
        }
        if let act = actualMinutes, act >= 0 {
            parts.append("act:\(act)m")
        }
        var seenTags = Set<String>()
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "-")
            guard !trimmed.isEmpty else { continue }
            let token = (trimmed.hasPrefix("@") || trimmed.hasPrefix("#")) ? trimmed : "@\(trimmed)"
            if seenTags.insert(token).inserted {
                parts.append(token)
            }
        }
        for key in customColumns.keys.sorted() {
            let val = (customColumns[key] ?? "")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !val.isEmpty {
                parts.append("[\(key):: \(val)]")
            }
        }
        parts.append(anchorID.markdownToken)
        return parts.joined(separator: " ")
    }

    /// Detects the dominant line ending in `utf8`, defaulting to `\n` for empty or LF documents.
    public static func detectPreferredLineEnding(in utf8: Data) -> String {
        var crlfCount = 0
        var lfCount = 0
        utf8.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            for i in 0..<buf.count where buf[i] == 0x0A {
                if i > 0 && buf[i - 1] == 0x0D { crlfCount += 1 } else { lfCount += 1 }
            }
        }
        return crlfCount > lfCount ? "\r\n" : "\n"
    }

    /// Appends `lineContent` to `document` preserving existing line endings and zero diff on prior bytes.
    public static func appendTaskLine(_ lineContent: String, to document: Data) -> AppendResult {
        let eol = detectPreferredLineEnding(in: document)
        let eolData = Data(eol.utf8)
        let lineBody = Data(lineContent.utf8)
        var updated = document
        var inserted = Data()
        let byteOffset = document.count

        if !document.isEmpty && document.last != 0x0A {
            inserted.append(eolData)
        }
        inserted.append(lineBody)
        inserted.append(eolData)
        updated.append(inserted)

        var existingLines = 0
        document.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            UTF8LineScanner.scanLines(in: buf) { _ in existingLines += 1 }
        }
        let lineNumber = existingLines + 1
        return AppendResult(
            updatedDocument: updated,
            insertedBytes: inserted,
            byteOffset: byteOffset,
            lineNumber: lineNumber
        )
    }

    /// Removes the exact line containing trailing `^anchorID` without altering any untouched bytes.
    public static func removeTaskLine(anchorID: AnchorID, from document: Data) throws -> RemovalResult {
        let targetBytes = Array(anchorID.rawValue.utf8)
        return try document.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }

            var found: UTF8LineSpan?
            UTF8LineScanner.scanLines(in: buffer) { span in
                guard found == nil,
                      let r = AnchorRelocator.extractTrailingAnchorRange(
                          in: buffer, start: span.contentStart, end: span.contentEnd
                      ),
                      AnchorRelocator.matchesIDBytes(in: buffer, idStart: r.tokenStart + 1, target: targetBytes) else {
                    return
                }
                found = span
            }
            guard let span = found, let base = buffer.baseAddress else {
                throw CodecError.anchorNotFound(anchorID)
            }
            let removed = Data(bytes: base + span.contentStart, count: span.lineEnd - span.contentStart)
            var updated = Data()
            updated.reserveCapacity(buffer.count - removed.count)
            if span.contentStart > 0 {
                updated.append(base, count: span.contentStart)
            }
            if span.lineEnd < buffer.count {
                updated.append(base + span.lineEnd, count: buffer.count - span.lineEnd)
            }
            return RemovalResult(
                updatedDocument: updated,
                removedBytes: removed,
                byteOffset: span.contentStart,
                lineNumber: span.lineNumber
            )
        }
    }

    /// Restores previously removed raw line bytes at `preferredOffset`, ensuring clean newline boundaries.
    public static func insertTaskLineBytes(_ lineBytes: Data, at preferredOffset: Int, into document: Data) -> Data {
        let safeOffset = max(0, min(preferredOffset, document.count))
        let eol = Data(detectPreferredLineEnding(in: document).utf8)
        var updated = Data()
        updated.reserveCapacity(document.count + lineBytes.count + eol.count)
        if safeOffset > 0 {
            let prefix = document[0..<safeOffset]
            updated.append(prefix)
            if prefix.last != 0x0A {
                updated.append(eol)
            }
        }
        updated.append(lineBytes)
        if safeOffset < document.count {
            if lineBytes.last != 0x0A {
                updated.append(eol)
            }
            updated.append(document[safeOffset..<document.count])
        }
        return updated
    }

    /// Removes the line matching `anchorID` if present; otherwise returns `document` untouched.
    public static func removeAnchorLineIfPresent(anchorID: AnchorID, from document: Data) -> Data {
        (try? removeTaskLine(anchorID: anchorID, from: document).updatedDocument) ?? document
    }

    /// Returns the raw single-line content bytes for `anchorID` without trailing line ending.
    public static func extractTaskLineContent(anchorID: AnchorID, from document: Data) throws -> Data {
        let targetBytes = Array(anchorID.rawValue.utf8)
        return try document.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }
            var found: UTF8LineSpan?
            UTF8LineScanner.scanLines(in: buffer) { span in
                guard found == nil,
                      let r = AnchorRelocator.extractTrailingAnchorRange(
                          in: buffer, start: span.contentStart, end: span.contentEnd
                      ),
                      AnchorRelocator.matchesIDBytes(in: buffer, idStart: r.tokenStart + 1, target: targetBytes) else {
                    return
                }
                found = span
            }
            guard let span = found, let base = buffer.baseAddress else {
                throw CodecError.anchorNotFound(anchorID)
            }
            return Data(bytes: base + span.contentStart, count: span.contentLength)
        }
    }
}
