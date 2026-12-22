import Foundation

/// Immutable document-scoped UTF-8 source and interned metadata shared across parsed `TaskNode`s.
public final class UTF8SourceBuffer: @unchecked Sendable {
    public let data: Data
    public let projectPath: String
    @usableFromInline var sections: [String]

    public init(data: Data, projectPath: String = "", initialSection: String = "") {
        self.data = data
        self.projectPath = projectPath
        self.sections = [initialSection]
    }

    /// Appends a section heading during single-threaded parsing before the document escapes.
    @inlinable
    public func appendSection(_ title: String) -> Int {
        let idx = sections.count
        sections.append(title)
        return idx
    }

    @inlinable
    public func section(at index: Int) -> String {
        guard index >= 0 && index < sections.count else { return "" }
        return sections[index]
    }

    @inlinable
    public func decodeString(start: Int, end: Int) -> String {
        guard start >= 0, end > start, end <= data.count else { return "" }
        return data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base + start, count: end - start), as: UTF8.self)
        }
    }
}

/// Owned string payload fallback for constructed/decoded/long-line `TaskNode` instances.
public final class OwnedTaskText: Sendable {
    public let projectPath: String
    public let section: String
    public let title: String
    public let rawLine: String

    public init(projectPath: String, section: String, title: String, rawLine: String) {
        self.projectPath = projectPath
        self.section = section
        self.title = title
        self.rawLine = rawLine
    }
}

/// Compact 24-byte storage for `projectPath`, `section`, `title`, and `rawLine` with 1 ARC ref.
public enum TaskTextStorage: Sendable, Equatable, Hashable {
    case slice(
        UTF8SourceBuffer,
        rawStart: UInt32,
        rawLen: UInt16,
        titleRelStart: UInt16,
        titleLen: UInt16,
        sectionIdx: UInt16
    )
    case owned(OwnedTaskText)

    @inlinable
    public static func makeSlice(
        source: UTF8SourceBuffer,
        rawStart: Int,
        rawEnd: Int,
        titleStart: Int,
        titleEnd: Int,
        sectionIdx: Int
    ) -> TaskTextStorage {
        let rawLen = rawEnd - rawStart
        let tRel = titleStart >= rawStart ? (titleStart - rawStart) : 0
        let tLen = titleEnd >= titleStart ? (titleEnd - titleStart) : 0
        if rawStart >= 0, rawStart <= Int(UInt32.max),
           rawLen >= 0, rawLen <= Int(UInt16.max),
           tRel >= 0, tRel <= Int(UInt16.max),
           tLen >= 0, tLen <= Int(UInt16.max),
           sectionIdx >= 0, sectionIdx <= Int(UInt16.max),
           rawEnd <= source.data.count {
            return .slice(
                source,
                rawStart: UInt32(rawStart),
                rawLen: UInt16(rawLen),
                titleRelStart: UInt16(tRel),
                titleLen: UInt16(tLen),
                sectionIdx: UInt16(sectionIdx)
            )
        }
        let rawStr = source.decodeString(start: rawStart, end: rawEnd)
        let titleStr = tLen > 0 ? source.decodeString(start: titleStart, end: titleEnd) : ""
        return .owned(OwnedTaskText(
            projectPath: source.projectPath,
            section: source.section(at: sectionIdx),
            title: titleStr,
            rawLine: rawStr
        ))
    }

    @inlinable public var projectPath: String {
        switch self {
        case .slice(let src, _, _, _, _, _): return src.projectPath
        case .owned(let o): return o.projectPath
        }
    }

    @inlinable public var section: String {
        switch self {
        case .slice(let src, _, _, _, _, let sIdx): return src.section(at: Int(sIdx))
        case .owned(let o): return o.section
        }
    }

    @inlinable public var title: String {
        switch self {
        case .slice(let src, let rs, _, let tRel, let tLen, _):
            guard tLen > 0 else { return "" }
            let s = Int(rs) + Int(tRel)
            return src.decodeString(start: s, end: s + Int(tLen))
        case .owned(let o): return o.title
        }
    }

    @inlinable public var rawLine: String {
        switch self {
        case .slice(let src, let rs, let rLen, _, _, _):
            let s = Int(rs)
            return src.decodeString(start: s, end: s + Int(rLen))
        case .owned(let o): return o.rawLine
        }
    }

    public static func == (lhs: TaskTextStorage, rhs: TaskTextStorage) -> Bool {
        if case let (.slice(sa, rsA, rlA, trA, tlA, siA), .slice(sb, rsB, rlB, trB, tlB, siB)) = (lhs, rhs),
           sa === sb && rsA == rsB && rlA == rlB && trA == trB && tlA == tlB && siA == siB {
            return true
        }
        return lhs.projectPath == rhs.projectPath &&
               lhs.section == rhs.section &&
               lhs.title == rhs.title &&
               lhs.rawLine == rhs.rawLine
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(projectPath)
        hasher.combine(section)
        hasher.combine(title)
        hasher.combine(rawLine)
    }
}

/// Immutable representation of a single Markdown task line and its attached notes.
public struct TaskNode: Sendable, Equatable, Hashable, Codable, Identifiable {
    public var id: AnchorID { anchorID }

    public let anchorID: AnchorID
    public let parentAnchorID: AnchorID?
    public let notes: [String]
    public let meta: InlineMeta
    @usableFromInline let text: TaskTextStorage
    @usableFromInline let lineNumberRaw: Int32
    @usableFromInline let indentLevelRaw: Int32
    public let status: TaskStatus
    public let fileExtras: TaskFileExtras?

    @inlinable public var projectPath: String { text.projectPath }
    @inlinable public var section: String { text.section }
    @inlinable public var title: String { text.title }
    @inlinable public var rawLine: String { text.rawLine }
    @inlinable public var lineNumber: Int { Int(lineNumberRaw) }
    @inlinable public var indentLevel: Int { Int(indentLevelRaw) }

    private enum CodingKeys: String, CodingKey {
        case anchorID, projectPath, section, lineNumber, indentLevel
        case parentAnchorID, status, title, notes, meta, rawLine, fileExtras
    }

    public init(
        anchorID: AnchorID,
        projectPath: String,
        section: String,
        lineNumber: Int,
        indentLevel: Int = 0,
        parentAnchorID: AnchorID? = nil,
        status: TaskStatus,
        title: String,
        notes: [String] = [],
        meta: InlineMeta = .empty,
        rawLine: String = "",
        fileExtras: TaskFileExtras? = nil
    ) {
        self.anchorID = anchorID
        self.parentAnchorID = parentAnchorID
        self.lineNumberRaw = Int32(lineNumber)
        self.indentLevelRaw = Int32(indentLevel)
        self.status = status
        self.notes = notes
        self.meta = meta
        self.fileExtras = fileExtras
        self.text = .owned(OwnedTaskText(projectPath: projectPath, section: section, title: title, rawLine: rawLine))
    }

    @inlinable
    public init(
        anchorID: AnchorID,
        lineNumber: Int,
        indentLevel: Int = 0,
        parentAnchorID: AnchorID? = nil,
        status: TaskStatus,
        notes: [String] = [],
        meta: InlineMeta = .empty,
        text: TaskTextStorage,
        fileExtras: TaskFileExtras? = nil
    ) {
        self.anchorID = anchorID
        self.parentAnchorID = parentAnchorID
        self.lineNumberRaw = Int32(lineNumber)
        self.indentLevelRaw = Int32(indentLevel)
        self.status = status
        self.notes = notes
        self.meta = meta
        self.fileExtras = fileExtras
        self.text = text
    }

    @inlinable
    public func replacingNotes(_ newNotes: [String]) -> TaskNode {
        TaskNode(
            anchorID: anchorID, lineNumber: lineNumber, indentLevel: indentLevel,
            parentAnchorID: parentAnchorID, status: status, notes: newNotes, meta: meta, text: text, fileExtras: fileExtras
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            anchorID: try c.decode(AnchorID.self, forKey: .anchorID),
            projectPath: try c.decode(String.self, forKey: .projectPath),
            section: try c.decode(String.self, forKey: .section),
            lineNumber: try c.decode(Int.self, forKey: .lineNumber),
            indentLevel: try c.decode(Int.self, forKey: .indentLevel),
            parentAnchorID: try c.decodeIfPresent(AnchorID.self, forKey: .parentAnchorID),
            status: try c.decode(TaskStatus.self, forKey: .status),
            title: try c.decode(String.self, forKey: .title),
            notes: try c.decode([String].self, forKey: .notes),
            meta: try c.decode(InlineMeta.self, forKey: .meta),
            rawLine: try c.decode(String.self, forKey: .rawLine),
            fileExtras: try c.decodeIfPresent(TaskFileExtras.self, forKey: .fileExtras)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(anchorID, forKey: .anchorID)
        try c.encode(projectPath, forKey: .projectPath)
        try c.encode(section, forKey: .section)
        try c.encode(lineNumber, forKey: .lineNumber)
        try c.encode(indentLevel, forKey: .indentLevel)
        try c.encodeIfPresent(parentAnchorID, forKey: .parentAnchorID)
        try c.encode(status, forKey: .status)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encode(meta, forKey: .meta)
        try c.encode(rawLine, forKey: .rawLine)
        try c.encodeIfPresent(fileExtras, forKey: .fileExtras)
    }
}
