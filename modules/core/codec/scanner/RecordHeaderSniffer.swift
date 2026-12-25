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

/// Rich YAML v2 header preview extracted from at most the first 1024 bytes via zero-copy `pread`.
public struct RecordHeaderSniffV2: Sendable, Equatable, Hashable {
    public let kind: FocalRecordKind
    public let schemaVersion: Int?
    public let id: String?
    public let projectID: String?
    public let parentID: String?
    public let code: String?
    public let title: String?

    public init(
        kind: FocalRecordKind,
        schemaVersion: Int? = nil,
        id: String? = nil,
        projectID: String? = nil,
        parentID: String? = nil,
        code: String? = nil,
        title: String? = nil
    ) {
        self.kind = kind
        self.schemaVersion = schemaVersion
        self.id = id
        self.projectID = projectID
        self.parentID = parentID
        self.code = code
        self.title = title
    }
}

/// Zero-copy POSIX `pread` sniffer inspecting only the first 1024 bytes of a `.md` file.
public enum RecordHeaderSniffer: Sendable {
    public static let headerByteLimit = 1024

    /// Reads at most 1KB via POSIX `pread` without allocating a full-file buffer or String.
    public static func sniff(url: URL) -> RecordHeaderSniffResult {
        withHeaderBytes(url: url) { sniff(bytes: $0) } ?? .none
    }

    /// Reads at most 1KB via POSIX `pread` and returns rich YAML v2 header metadata when matched.
    public static func sniffV2(url: URL) -> RecordHeaderSniffV2? {
        withHeaderBytes(url: url) { sniffV2(bytes: $0) } ?? nil
    }

    /// Sniffs the first 1KB of an in-memory `Data` payload.
    public static func sniff(data: Data) -> RecordHeaderSniffResult {
        let count = min(data.count, headerByteLimit)
        guard count > 0 else { return .none }
        return data.prefix(count).withUnsafeBytes { raw in
            sniff(bytes: raw.bindMemory(to: UInt8.self))
        }
    }

    /// Sniffs rich YAML v2 header metadata from at most the first 1KB of `Data`.
    public static func sniffV2(data: Data) -> RecordHeaderSniffV2? {
        let count = min(data.count, headerByteLimit)
        guard count > 0 else { return nil }
        return data.prefix(count).withUnsafeBytes { raw in
            sniffV2(bytes: raw.bindMemory(to: UInt8.self))
        }
    }

    /// Pure byte-slice sniffer over at most `headerByteLimit` bytes; zero interference with plain notes.
    public static func sniff(bytes: UnsafeBufferPointer<UInt8>) -> RecordHeaderSniffResult {
        guard let v2 = sniffV2(bytes: bytes) else { return .none }
        return .matched(kind: v2.kind, id: v2.id, parentID: v2.projectID ?? v2.parentID)
    }

    /// Pure byte-slice YAML v2 sniffer over at most `headerByteLimit` bytes.
    public static func sniffV2(bytes: UnsafeBufferPointer<UInt8>) -> RecordHeaderSniffV2? {
        let n = min(bytes.count, headerByteLimit)
        guard n >= 4, let base = bytes.baseAddress else { return nil }
        var cursor = (n >= 3 && base[0] == 0xEF && base[1] == 0xBB && base[2] == 0xBF) ? 3 : 0
        guard let openEnd = matchDelimiterLine(base: base, start: cursor, limit: n) else { return nil }
        cursor = openEnd

        var hasTask = false; var hasClip = false; var sawYAMLKey = false; var hasProjectIDKey = false
        var schemaVersion: Int?; var parsedID: String?; var parsedProjectID: String?
        var parsedParentID: String?; var parsedLegacyParent: String?; var parsedCode: String?; var parsedTitle: String?

        while cursor < n {
            let lineEnd = findLineEnd(base: base, start: cursor, limit: n)
            let contentEnd = stripTrailingCR(base: base, start: cursor, lineEnd: lineEnd)
            let (tStart, tEnd) = trimASCIIWhitespace(base: base, start: cursor, end: contentEnd)
            if isTripleDash(base: base, start: tStart, end: tEnd) { break }
            if tStart < tEnd && base[tStart] != 0x23 {
                if base[cursor] != 0x20 && base[cursor] != 0x09 {
                    guard let colonIdx = findByte(0x3A, base: base, start: tStart, end: tEnd), colonIdx > tStart else {
                        if lineEnd == n && n == headerByteLimit { break }
                        return nil
                    }
                    sawYAMLKey = true
                    let (kStart, kEnd) = trimASCIIWhitespace(base: base, start: tStart, end: colonIdx)
                    let (vStart, vEnd) = stripQuotesAndComment(base: base, start: colonIdx + 1, end: tEnd)
                    if equalsASCII(base, start: kStart, end: kEnd, literal: "task") {
                        if isFlagY(base, start: vStart, end: vEnd) { hasTask = true }
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "clip") {
                        if isFlagY(base, start: vStart, end: vEnd) { hasClip = true }
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "schema_v") {
                        schemaVersion = nonEmptyNullFiltered(base, start: vStart, end: vEnd).flatMap(Int.init)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "id") {
                        parsedID = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "project_id") {
                        hasProjectIDKey = true
                        parsedProjectID = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "parent_id") {
                        parsedParentID = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "parent") {
                        parsedLegacyParent = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "code") {
                        parsedCode = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    } else if equalsASCII(base, start: kStart, end: kEnd, literal: "title") {
                        parsedTitle = nonEmptyNullFiltered(base, start: vStart, end: vEnd)
                    }
                }
            }
            cursor = lineEnd < n ? lineEnd + 1 : n
        }

        guard sawYAMLKey else { return nil }
        let kind: FocalRecordKind = hasTask ? .task : (hasClip ? .clip : .task)
        guard hasTask || hasClip else { return nil }
        let isV2 = hasProjectIDKey || (schemaVersion ?? 1) >= 2
        return RecordHeaderSniffV2(
            kind: kind,
            schemaVersion: schemaVersion,
            id: parsedID,
            projectID: isV2 ? parsedProjectID : parsedParentID,
            parentID: isV2 ? (parsedParentID ?? parsedLegacyParent) : parsedLegacyParent,
            code: parsedCode,
            title: parsedTitle
        )
    }

    private static func withHeaderBytes<T>(url: URL, _ body: (UnsafeBufferPointer<UInt8>) -> T) -> T? {
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY)
        }
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: headerByteLimit) { raw in
            guard let base = raw.baseAddress else { return nil }
            var total = 0
            while total < headerByteLimit {
                let n = pread(fd, base.advanced(by: total), headerByteLimit - total, off_t(total))
                if n > 0 { total += n }
                else if n == 0 { break }
                else if errno == EINTR { continue }
                else { return nil }
            }
            guard total > 0 else { return nil }
            return body(UnsafeBufferPointer(start: base, count: total))
        }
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
