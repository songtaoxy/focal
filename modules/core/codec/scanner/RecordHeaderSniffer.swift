import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Result of zero-copy 1KB POSIX `pread` header sniffing for explicit `task: Y` / `clip: Y` flags.
public enum RecordHeaderSniffResult: Sendable, Equatable, Hashable {
    case none
    case matched(kind: FocalRecordKind, id: String?, parentID: String?)
}

/// Zero-copy POSIX `pread` sniffer inspecting only the first 1024 bytes of a `.md` file.
public enum RecordHeaderSniffer: Sendable {
    public static let headerByteLimit = 1024

    /// Reads at most 1KB via POSIX `pread` without allocating a full-file buffer or String.
    public static func sniff(url: URL) -> RecordHeaderSniffResult {
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY)
        }
        guard fd >= 0 else { return .none }
        defer { close(fd) }

        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: headerByteLimit) { raw in
            guard let base = raw.baseAddress else { return .none }
            var total = 0
            while total < headerByteLimit {
                let n = pread(fd, base.advanced(by: total), headerByteLimit - total, off_t(total))
                if n > 0 {
                    total += n
                } else if n == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    return .none
                }
            }
            guard total > 0 else { return .none }
            return sniff(bytes: UnsafeBufferPointer(start: base, count: total))
        }
    }

    /// Sniffs the first 1KB of an in-memory `Data` payload.
    public static func sniff(data: Data) -> RecordHeaderSniffResult {
        let count = min(data.count, headerByteLimit)
        guard count > 0 else { return .none }
        return data.prefix(count).withUnsafeBytes { raw in
            sniff(bytes: raw.bindMemory(to: UInt8.self))
        }
    }

    /// Pure byte-slice sniffer over at most `headerByteLimit` bytes; zero interference with plain notes.
    public static func sniff(bytes: UnsafeBufferPointer<UInt8>) -> RecordHeaderSniffResult {
        let n = min(bytes.count, headerByteLimit)
        guard n >= 4, let base = bytes.baseAddress else { return .none }

        var cursor = 0
        if n >= 3 && base[0] == 0xEF && base[1] == 0xBB && base[2] == 0xBF {
            cursor = 3
        }
        guard let openEnd = matchDelimiterLine(base: base, start: cursor, limit: n) else {
            return .none
        }
        cursor = openEnd

        var hasTask = false
        var hasClip = false
        var parsedID: String?
        var parsedParentID: String?
        var sawYAMLKey = false

        while cursor < n {
            let lineEnd = findLineEnd(base: base, start: cursor, limit: n)
            let contentEnd = stripTrailingCR(base: base, start: cursor, lineEnd: lineEnd)
            let (tStart, tEnd) = trimASCIIWhitespace(base: base, start: cursor, end: contentEnd)

            if isTripleDash(base: base, start: tStart, end: tEnd) {
                break
            }
            if tStart < tEnd && base[tStart] != 0x23 { // non-empty, non-comment
                let isIndented = base[cursor] == 0x20 || base[cursor] == 0x09
                if !isIndented {
                    guard let colonIdx = findByte(0x3A, base: base, start: tStart, end: tEnd),
                          colonIdx > tStart else {
                        return .none
                    }
                    sawYAMLKey = true
                    let (kStart, kEnd) = trimASCIIWhitespace(base: base, start: tStart, end: colonIdx)
                    let (vStart, vEnd) = stripQuotesAndComment(base: base, start: colonIdx + 1, end: tEnd)

                    if equalsASCII(base, start: kStart, end: kEnd, literal: "task") {
                        if isFlagY(base, start: vStart, end: vEnd) { hasTask = true }
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "clip") {
                        if isFlagY(base, start: vStart, end: vEnd) { hasClip = true }
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "id") {
                        parsedID = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "parent_id") {
                        parsedParentID = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    }
                }
            }
            cursor = lineEnd < n ? lineEnd + 1 : n
        }

        guard sawYAMLKey else { return .none }
        if hasTask {
            return .matched(kind: .task, id: parsedID, parentID: parsedParentID)
        }
        if hasClip {
            return .matched(kind: .clip, id: parsedID, parentID: parsedParentID)
        }
        return .none
    }

    @inline(__always)
    private static func matchDelimiterLine(base: UnsafePointer<UInt8>, start: Int, limit: Int) -> Int? {
        let lineEnd = findLineEnd(base: base, start: start, limit: limit)
        let contentEnd = stripTrailingCR(base: base, start: start, lineEnd: lineEnd)
        let (tStart, tEnd) = trimASCIIWhitespace(base: base, start: start, end: contentEnd)
        guard isTripleDash(base: base, start: tStart, end: tEnd), lineEnd < limit else { return nil }
        return lineEnd + 1
    }

    @inline(__always)
    private static func isTripleDash(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        end - start == 3 && base[start] == 0x2D && base[start + 1] == 0x2D && base[start + 2] == 0x2D
    }

    @inline(__always)
    private static func findLineEnd(base: UnsafePointer<UInt8>, start: Int, limit: Int) -> Int {
        var i = start
        while i < limit && base[i] != 0x0A { i += 1 }
        return i
    }

    @inline(__always)
    private static func stripTrailingCR(base: UnsafePointer<UInt8>, start: Int, lineEnd: Int) -> Int {
        (lineEnd > start && base[lineEnd - 1] == 0x0D) ? lineEnd - 1 : lineEnd
    }

    @inline(__always)
    private static func trimASCIIWhitespace(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (Int, Int) {
        var s = start
        var e = end
        while s < e && (base[s] == 0x20 || base[s] == 0x09) { s += 1 }
        while e > s && (base[e - 1] == 0x20 || base[e - 1] == 0x09) { e -= 1 }
        return (s, e)
    }

    @inline(__always)
    private static func findByte(_ target: UInt8, base: UnsafePointer<UInt8>, start: Int, end: Int) -> Int? {
        var i = start
        while i < end {
            if base[i] == target { return i }
            i += 1
        }
        return nil
    }

    private static func stripQuotesAndComment(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (Int, Int) {
        var (s, e) = trimASCIIWhitespace(base: base, start: start, end: end)
        guard s < e else { return (s, e) }
        let first = base[s]
        if first == 0x22 || first == 0x27 {
            var i = s + 1
            while i < e {
                if first == 0x22 && base[i] == 0x5C {
                    i += 2
                    continue
                }
                if base[i] == first {
                    return trimASCIIWhitespace(base: base, start: s + 1, end: i)
                }
                i += 1
            }
            return (s, e)
        }
        var i = s
        while i < e {
            if base[i] == 0x23 && (i == s || base[i - 1] == 0x20 || base[i - 1] == 0x09) {
                e = i
                break
            }
            i += 1
        }
        return trimASCIIWhitespace(base: base, start: s, end: e)
    }

    @inline(__always)
    private static func isFlagY(_ base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        end - start == 1 && (base[start] == 0x59 || base[start] == 0x79) // 'Y' or 'y'
    }

    @inline(__always)
    private static func equalsASCII(_ base: UnsafePointer<UInt8>, start: Int, end: Int, literal: StaticString) -> Bool {
        let len = literal.utf8CodeUnitCount
        guard end - start == len else { return false }
        return literal.withUTF8Buffer { lit in
            for i in 0..<len where base[start + i] != lit[i] { return false }
            return true
        }
    }

    private static func nonEmptyNullFiltered(_ base: UnsafePointer<UInt8>, start: Int, end: Int) -> String? {
        guard start < end else { return nil }
        if equalsASCII(base, start: start, end: end, literal: "null") { return nil }
        if end - start == 1 && base[start] == 0x7E { return nil } // "~"
        return String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: end - start), as: UTF8.self)
    }
}
