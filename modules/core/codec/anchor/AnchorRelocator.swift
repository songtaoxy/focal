import Foundation

/// Locates stable `^xxxxxx` anchors inside UTF-8 line spans and forbids anchor removal.
public enum AnchorRelocator {
    /// Extracted anchor match with exact byte offsets of `^xxxxxx`.
    public struct Match: Sendable, Equatable {
        public let anchorID: AnchorID
        public let tokenStart: Int
        public let tokenEnd: Int

        public init(anchorID: AnchorID, tokenStart: Int, tokenEnd: Int) {
            self.anchorID = anchorID
            self.tokenStart = tokenStart
            self.tokenEnd = tokenEnd
        }
    }

    /// Extracts raw byte range of trailing `^xxxxxx` without allocating `String` or `AnchorID`.
    @inline(__always)
    public static func extractTrailingAnchorRange(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> (tokenStart: Int, tokenEnd: Int)? {
        guard let base = buffer.baseAddress else { return nil }
        var tokenEnd = end
        while tokenEnd > start && (base[tokenEnd - 1] == 0x20 || base[tokenEnd - 1] == 0x09) {
            tokenEnd -= 1
        }
        let tokenLen = 7 // '^' + 6 chars
        guard tokenEnd - start >= tokenLen else { return nil }

        let tokenStart = tokenEnd - tokenLen
        guard base[tokenStart] == 0x5E else { return nil }
        if tokenStart > start && base[tokenStart - 1] != 0x20 && base[tokenStart - 1] != 0x09 {
            return nil
        }
        guard CrockfordBase32Generator.isValidBytes(in: buffer, start: tokenStart + 1, end: tokenEnd) else {
            return nil
        }
        return (tokenStart, tokenEnd)
    }

    /// Extracts trailing `^xxxxxx` from `[start, end)` after ignoring trailing ASCII whitespace.
    @inline(__always)
    public static func extractTrailingAnchor(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> Match? {
        guard let range = extractTrailingAnchorRange(in: buffer, start: start, end: end) else {
            return nil
        }
        let raw = UTF8LineScanner.decodeValidatedString(in: buffer, start: range.tokenStart + 1, end: range.tokenEnd)
        return Match(anchorID: AnchorID(validatedRawValue: raw), tokenStart: range.tokenStart, tokenEnd: range.tokenEnd)
    }

    /// Finds the line index matching `anchorID`, or nil if absent.
    public static func locate(
        anchorID: AnchorID,
        in buffer: UnsafeBufferPointer<UInt8>,
        spans: [UTF8LineSpan]
    ) -> Int? {
        let target = Array(anchorID.rawValue.utf8)
        for (idx, span) in spans.enumerated() {
            guard let r = extractTrailingAnchorRange(in: buffer, start: span.contentStart, end: span.contentEnd) else {
                continue
            }
            if matchesIDBytes(in: buffer, idStart: r.tokenStart + 1, target: target) {
                return idx
            }
        }
        return nil
    }

    /// Builds a single-pass map from `AnchorID` to line span index.
    public static func locateAll(
        in buffer: UnsafeBufferPointer<UInt8>,
        spans: [UTF8LineSpan]
    ) -> [AnchorID: Int] {
        var map: [AnchorID: Int] = [:]
        map.reserveCapacity(spans.count)
        for (idx, span) in spans.enumerated() {
            guard let found = extractTrailingAnchor(in: buffer, start: span.contentStart, end: span.contentEnd) else {
                continue
            }
            if map[found.anchorID] == nil { map[found.anchorID] = idx }
        }
        return map
    }

    /// Verifies that patching did not strip or alter a line's stable anchor token.
    public static func validateAnchorPreservation(
        anchorID: AnchorID,
        patchedLineBytes: [UInt8]
    ) throws {
        let preserved = patchedLineBytes.withUnsafeBufferPointer { buf -> Bool in
            guard let found = extractTrailingAnchor(in: buf, start: 0, end: buf.count) else {
                return false
            }
            return found.anchorID == anchorID
        }
        guard preserved else {
            throw CodecError.anchorRemovalForbidden(anchorID)
        }
    }

    @inline(__always)
    static func matchesIDBytes(
        in buffer: UnsafeBufferPointer<UInt8>,
        idStart: Int,
        target: [UInt8]
    ) -> Bool {
        buffer[idStart] == target[0] &&
        buffer[idStart + 1] == target[1] &&
        buffer[idStart + 2] == target[2] &&
        buffer[idStart + 3] == target[3] &&
        buffer[idStart + 4] == target[4] &&
        buffer[idStart + 5] == target[5]
    }
}
