import Foundation

/// Parsed YAML frontmatter metadata and body start index.
public struct FrontmatterResult: Sendable, Equatable {
    public let frontmatter: [String: String]
    public let rawFrontmatter: String
    public let bodyStartSpanIndex: Int

    public init(
        frontmatter: [String: String],
        rawFrontmatter: String,
        bodyStartSpanIndex: Int
    ) {
        self.frontmatter = frontmatter
        self.rawFrontmatter = rawFrontmatter
        self.bodyStartSpanIndex = bodyStartSpanIndex
    }
}

/// Zero-regex scanner for leading YAML frontmatter and `## Section` headings.
public enum FrontmatterScanner {
    /// Parses optional YAML frontmatter bounded by `---` lines at the top of the document.
    public static func parseFrontmatter(
        in buffer: UnsafeBufferPointer<UInt8>,
        spans: [UTF8LineSpan]
    ) -> FrontmatterResult {
        guard let first = spans.first,
              isDelimiterLine(in: buffer, span: first) else {
            return FrontmatterResult(frontmatter: [:], rawFrontmatter: "", bodyStartSpanIndex: 0)
        }

        var closingIndex: Int?
        var idx = 1
        while idx < spans.count {
            if isDelimiterLine(in: buffer, span: spans[idx]) {
                closingIndex = idx
                break
            }
            idx += 1
        }

        guard let endIdx = closingIndex else {
            return FrontmatterResult(frontmatter: [:], rawFrontmatter: "", bodyStartSpanIndex: 0)
        }

        var fields: [String: String] = [:]
        for lineIdx in 1..<endIdx {
            let span = spans[lineIdx]
            var colonPos = -1
            var pos = span.contentStart
            while pos < span.contentEnd {
                if buffer[pos] == 0x3A { // ':'
                    colonPos = pos
                    break
                }
                pos += 1
            }
            guard colonPos > span.contentStart else { continue }
            let keyRange = UTF8LineScanner.trimASCIIWhitespace(
                in: buffer,
                start: span.contentStart,
                end: colonPos
            )
            var valRange = UTF8LineScanner.trimASCIIWhitespace(
                in: buffer,
                start: colonPos + 1,
                end: span.contentEnd
            )
            if valRange.end - valRange.start >= 2 {
                let firstByte = buffer[valRange.start]
                let lastByte = buffer[valRange.end - 1]
                if (firstByte == 0x22 && lastByte == 0x22) ||
                   (firstByte == 0x27 && lastByte == 0x27) {
                    valRange = (valRange.start + 1, valRange.end - 1)
                }
            }
            guard keyRange.start < keyRange.end else { continue }
            let key = UTF8LineScanner.decodeString(in: buffer, start: keyRange.start, end: keyRange.end)
            let value = UTF8LineScanner.decodeString(in: buffer, start: valRange.start, end: valRange.end)
            fields[key] = value
        }

        let rawEnd = spans[endIdx].lineEnd
        let rawFrontmatter = UTF8LineScanner.decodeString(in: buffer, start: first.contentStart, end: rawEnd)
        return FrontmatterResult(
            frontmatter: fields,
            rawFrontmatter: rawFrontmatter,
            bodyStartSpanIndex: endIdx + 1
        )
    }

    /// Parses a `## Section` heading line, returning nil for non-H2 lines.
    public static func parseSectionTitle(
        in buffer: UnsafeBufferPointer<UInt8>,
        span: UTF8LineSpan
    ) -> String? {
        let start = span.contentStart
        let end = span.contentEnd
        guard end - start >= 3,
              buffer[start] == 0x23,     // '#'
              buffer[start + 1] == 0x23, // '#'
              UTF8LineScanner.isASCIIWhitespace(buffer[start + 2]) else {
            return nil
        }
        let titleRange = UTF8LineScanner.trimASCIIWhitespace(in: buffer, start: start + 3, end: end)
        guard titleRange.start < titleRange.end else { return nil }
        return UTF8LineScanner.decodeString(in: buffer, start: titleRange.start, end: titleRange.end)
    }

    /// Builds a `ProjectHeader` from normalized path, frontmatter, and detected line ending.
    public static func makeProjectHeader(
        projectPath: String,
        frontmatter: FrontmatterResult,
        lineEnding: LineEnding
    ) -> ProjectHeader {
        let (pathArea, slug) = splitProjectPath(projectPath)
        let area = pathArea ?? frontmatter.frontmatter["area"] ?? "default"
        let title = frontmatter.frontmatter["title"] ?? slug
        return ProjectHeader(
            area: area,
            slug: slug,
            relativePath: projectPath,
            title: title,
            frontmatter: frontmatter.frontmatter,
            lineEnding: lineEnding,
            rawFrontmatter: frontmatter.rawFrontmatter
        )
    }

    private static func isDelimiterLine(
        in buffer: UnsafeBufferPointer<UInt8>,
        span: UTF8LineSpan
    ) -> Bool {
        let trimmed = UTF8LineScanner.trimASCIIWhitespace(
            in: buffer,
            start: span.contentStart,
            end: span.contentEnd
        )
        return trimmed.end - trimmed.start == 3 &&
               buffer[trimmed.start] == 0x2D &&
               buffer[trimmed.start + 1] == 0x2D &&
               buffer[trimmed.start + 2] == 0x2D
    }

    private static func splitProjectPath(_ path: String) -> (area: String?, slug: String) {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let parts = normalized.split(separator: "/").map(String.init)
        let last = parts.last ?? normalized
        let slug = last.hasSuffix(".md") ? String(last.dropLast(3)) : last
        if let areasIdx = parts.firstIndex(of: "areas"), areasIdx + 2 < parts.count {
            return (parts[areasIdx + 1], slug)
        }
        if parts.count >= 2 {
            return (parts[parts.count - 2], slug)
        }
        return (nil, slug)
    }
}

