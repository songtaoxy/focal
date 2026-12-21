import Foundation

/// Byte-range descriptor for a single line inside a UTF-8 buffer.
public struct UTF8LineSpan: Sendable, Equatable {
    public let contentStart: Int
    public let contentEnd: Int
    public let lineEnd: Int
    public let hasCRLF: Bool
    public let lineNumber: Int

    @inlinable
    public init(contentStart: Int, contentEnd: Int, lineEnd: Int, hasCRLF: Bool, lineNumber: Int) {
        self.contentStart = contentStart
        self.contentEnd = contentEnd
        self.lineEnd = lineEnd
        self.hasCRLF = hasCRLF
        self.lineNumber = lineNumber
    }

    @inlinable
    public var contentLength: Int { contentEnd - contentStart }
}

/// Zero-allocation UTF-8 byte-stream line scanner and validator.
public enum UTF8LineScanner {
    @inlinable
    public static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09
    }

    @inlinable
    public static func trimASCIIWhitespace(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> (start: Int, end: Int) {
        var lo = start
        var hi = end
        while lo < hi && isASCIIWhitespace(buffer[lo]) { lo += 1 }
        while hi > lo && isASCIIWhitespace(buffer[hi - 1]) { hi -= 1 }
        return (lo, hi)
    }

    /// Fast RFC 3629 UTF-8 validator with 8-byte SWAR ASCII fast path.
    public static func isValidUTF8(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = buffer.count
        guard let base = buffer.baseAddress else { return true }
        let raw = UnsafeRawPointer(base)
        var i = 0
        while i + 8 <= count {
            let word = raw.loadUnaligned(fromByteOffset: i, as: UInt64.self)
            if (word & 0x8080_8080_8080_8080) == 0 {
                i += 8
                continue
            }
            if !validateNonASCII(buffer, index: &i) { return false }
        }
        while i < count {
            if buffer[i] < 0x80 {
                i += 1
            } else if !validateNonASCII(buffer, index: &i) {
                return false
            }
        }
        return true
    }

    private static func validateNonASCII(_ buffer: UnsafeBufferPointer<UInt8>, index i: inout Int) -> Bool {
        while i < buffer.count && buffer[i] < 0x80 { i += 1 }
        guard i < buffer.count else { return true }
        let count = buffer.count
        let b0 = buffer[i]
        guard b0 >= 0xC2 && b0 <= 0xF4 else { return false }
        if b0 < 0xE0 {
            guard i + 1 < count, (buffer[i + 1] & 0xC0) == 0x80 else { return false }
            i += 2
        } else if b0 < 0xF0 {
            guard i + 2 < count else { return false }
            let b1 = buffer[i + 1], b2 = buffer[i + 2]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { return false }
            if (b0 == 0xE0 && b1 < 0xA0) || (b0 == 0xED && b1 >= 0xA0) { return false }
            i += 3
        } else {
            guard i + 3 < count else { return false }
            let b1 = buffer[i + 1], b2 = buffer[i + 2], b3 = buffer[i + 3]
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return false }
            if (b0 == 0xF0 && b1 < 0x90) || (b0 == 0xF4 && b1 >= 0x90) { return false }
            i += 4
        }
        return true
    }

    /// Detects dominant line ending style (`.crlf` vs `.lf`) using `memchr`.
    public static func detectLineEnding(in buffer: UnsafeBufferPointer<UInt8>) -> LineEnding {
        var crlfCount = 0
        var lfCount = 0
        scanLines(in: buffer) { span in
            if span.lineEnd > span.contentEnd {
                if span.hasCRLF { crlfCount += 1 } else { lfCount += 1 }
            }
        }
        return (crlfCount > 0 && crlfCount >= lfCount) ? .crlf : .lf
    }

    /// Iterates every line span in a single `memchr`-accelerated linear pass.
    @inlinable
    public static func scanLines(
        in buffer: UnsafeBufferPointer<UInt8>,
        _ body: (UTF8LineSpan) throws -> Void
    ) rethrows {
        let count = buffer.count
        guard count > 0, let base = buffer.baseAddress else { return }

        var lineStart = 0
        var lineNumber = 1
        while lineStart < count {
            if let nlPtr = memchr(base + lineStart, 0x0A, count - lineStart) {
                let nlIdx = base.distance(to: nlPtr.assumingMemoryBound(to: UInt8.self))
                let hasCRLF = nlIdx > lineStart && base[nlIdx - 1] == 0x0D
                let contentEnd = hasCRLF ? (nlIdx - 1) : nlIdx
                try body(UTF8LineSpan(
                    contentStart: lineStart,
                    contentEnd: contentEnd,
                    lineEnd: nlIdx + 1,
                    hasCRLF: hasCRLF,
                    lineNumber: lineNumber
                ))
                lineNumber += 1
                lineStart = nlIdx + 1
            } else {
                try body(UTF8LineSpan(
                    contentStart: lineStart,
                    contentEnd: count,
                    lineEnd: count,
                    hasCRLF: false,
                    lineNumber: lineNumber
                ))
                break
            }
        }
    }

    /// Collects all line spans into a pre-sized contiguous array.
    public static func collectLineSpans(in buffer: UnsafeBufferPointer<UInt8>) -> [UTF8LineSpan] {
        var spans: [UTF8LineSpan] = []
        spans.reserveCapacity(max(16, buffer.count / 64))
        scanLines(in: buffer) { spans.append($0) }
        return spans
    }

    /// Decodes a byte slice directly as UTF-8.
    @inlinable
    public static func decodeString(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> String {
        guard start < end, let base = buffer.baseAddress else { return "" }
        return String(decoding: UnsafeBufferPointer(start: base + start, count: end - start), as: UTF8.self)
    }

    /// Decodes a slice from an already UTF-8-validated buffer without re-validation.
    @inline(__always)
    static func decodeValidatedString(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int
    ) -> String {
        let count = end - start
        guard count > 0, let base = buffer.baseAddress else { return "" }
        return String(unsafeUninitializedCapacity: count) { dst in
            dst.baseAddress!.initialize(from: base + start, count: count)
            return count
        }
    }

    /// Compares a byte slice against static ASCII UTF-8 bytes without allocation.
    @inlinable
    public static func equalsBytes(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int,
        _ literal: StaticString
    ) -> Bool {
        let len = end - start
        guard len == literal.utf8CodeUnitCount else { return false }
        return literal.withUTF8Buffer { lit in
            for idx in 0..<len where buffer[start + idx] != lit[idx] { return false }
            return true
        }
    }

    /// Checks whether a byte slice starts with static ASCII UTF-8 bytes.
    @inlinable
    public static func hasPrefix(
        in buffer: UnsafeBufferPointer<UInt8>,
        start: Int,
        end: Int,
        _ prefix: StaticString
    ) -> Bool {
        let pLen = prefix.utf8CodeUnitCount
        guard end - start >= pLen else { return false }
        return prefix.withUTF8Buffer { lit in
            for idx in 0..<pLen where buffer[start + idx] != lit[idx] { return false }
            return true
        }
    }
}
