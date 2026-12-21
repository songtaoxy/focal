import Foundation

/// Applies targeted line patches bottom-up so untouched lines retain zero byte diff.
public enum BottomUpBatchApplier {
    /// Applies `patches` in descending line order while copying non-target byte ranges verbatim.
    public static func apply(_ patches: [TaskLinePatch], to utf8: Data) throws -> Data {
        if patches.isEmpty { return utf8 }

        return try utf8.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }

            // Collect raw 6-byte targets so scanning skips String/Dictionary allocations.
            var targetIDs: [AnchorID] = []
            var targetBytes: [[UInt8]] = []
            var grouped: [AnchorID: [TaskLinePatch]] = [:]
            for patch in patches {
                if grouped[patch.anchorID] == nil {
                    targetIDs.append(patch.anchorID)
                    targetBytes.append(Array(patch.anchorID.rawValue.utf8))
                }
                grouped[patch.anchorID, default: []].append(patch)
            }

            // Single-pass memchr scan locating only lines matching target anchors.
            var matched: [(span: UTF8LineSpan, anchorID: AnchorID)] = []
            matched.reserveCapacity(targetIDs.count)
            var foundCount = 0

            UTF8LineScanner.scanLines(in: buffer) { span in
                guard foundCount < targetIDs.count,
                      let r = AnchorRelocator.extractTrailingAnchorRange(
                          in: buffer, start: span.contentStart, end: span.contentEnd
                      ) else { return }
                let idStart = r.tokenStart + 1
                for i in 0..<targetIDs.count {
                    if AnchorRelocator.matchesIDBytes(in: buffer, idStart: idStart, target: targetBytes[i]) {
                        matched.append((span, targetIDs[i]))
                        foundCount += 1
                        break
                    }
                }
            }

            if foundCount < targetIDs.count {
                let foundSet = Set(matched.map(\.anchorID))
                for id in targetIDs where !foundSet.contains(id) {
                    throw CodecError.anchorNotFound(id)
                }
            }

            // Compute patched payloads bottom-up (descending line order).
            var replacements: [(span: UTF8LineSpan, bytes: [UInt8])] = []
            replacements.reserveCapacity(matched.count)
            for item in matched.reversed() {
                let patched = try LineCSTPatcher.patchLine(
                    bytes: buffer, span: item.span, patches: grouped[item.anchorID] ?? []
                )
                replacements.append((span: item.span, bytes: patched))
            }

            // Reassemble output in forward order using verbatim byte copies.
            var output = Data()
            output.reserveCapacity(buffer.count + matched.count * 16)
            var cursor = 0
            for item in replacements.reversed() {
                let span = item.span
                if cursor < span.contentStart {
                    output.append(buffer.baseAddress! + cursor, count: span.contentStart - cursor)
                }
                output.append(contentsOf: item.bytes)
                cursor = span.contentEnd
            }
            if cursor < buffer.count {
                output.append(buffer.baseAddress! + cursor, count: buffer.count - cursor)
            }
            return output
        }
    }
}

/// Bare-metal zero-regex implementation of `CodecPort`.
public struct FocalCodec: CodecPort, Sendable {
    private let generator = CrockfordBase32Generator()

    public init() {}

    public func parseDocument(utf8: Data, projectPath: String) throws -> ParsedDocument {
        try utf8.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }

            // Single-pass scan for frontmatter, line ending stats, sections, tasks, and notes.
            var crlfCount = 0
            var lfCount = 0
            var lineCount = 0
            var inFrontmatter = false
            var frontmatterClosed = false
            var fmSpans: [UTF8LineSpan] = []

            var sections: [DocumentSection] = []
            var tasks: [TaskNode] = []
            tasks.reserveCapacity(max(16, buffer.count / 90))

            var currentSectionIndex = 0
            var parentStack: [(indentLevel: Int, taskIndex: Int)] = []
            parentStack.reserveCapacity(8)
            var pendingNotes: [String] = []
            var lastTaskIndex: Int = -1
            let cache = ParseScratchCache()
            let rawSource = UTF8SourceBuffer(data: utf8, projectPath: projectPath)

            let count = buffer.count
            if count > 0, let base = buffer.baseAddress {
                var lineStart = 0
                while lineStart < count {
                    let lineEnd: Int
                    let contentEnd: Int
                    let hasCRLF: Bool
                    if let nlPtr = memchr(base + lineStart, 0x0A, count - lineStart) {
                        let nlIdx = base.distance(to: nlPtr.assumingMemoryBound(to: UInt8.self))
                        hasCRLF = nlIdx > lineStart && base[nlIdx - 1] == 0x0D
                        contentEnd = hasCRLF ? (nlIdx - 1) : nlIdx
                        lineEnd = nlIdx + 1
                    } else {
                        hasCRLF = false
                        contentEnd = count
                        lineEnd = count
                    }

                    lineCount += 1
                    let span = UTF8LineSpan(
                        contentStart: lineStart, contentEnd: contentEnd,
                        lineEnd: lineEnd, hasCRLF: hasCRLF, lineNumber: lineCount
                    )
                    lineStart = lineEnd

                    if lineEnd > contentEnd {
                        if hasCRLF { crlfCount += 1 } else { lfCount += 1 }
                    }

                    if lineCount == 1 {
                        let trimmed = UTF8LineScanner.trimASCIIWhitespace(in: buffer, start: span.contentStart, end: span.contentEnd)
                        if trimmed.end - trimmed.start == 3 &&
                           base[trimmed.start] == 0x2D && base[trimmed.start + 1] == 0x2D && base[trimmed.start + 2] == 0x2D {
                            inFrontmatter = true
                            fmSpans.append(span)
                            continue
                        }
                    } else if inFrontmatter && !frontmatterClosed {
                        fmSpans.append(span)
                        let trimmed = UTF8LineScanner.trimASCIIWhitespace(in: buffer, start: span.contentStart, end: span.contentEnd)
                        if trimmed.end - trimmed.start == 3 &&
                           base[trimmed.start] == 0x2D && base[trimmed.start + 1] == 0x2D && base[trimmed.start + 2] == 0x2D {
                            frontmatterClosed = true
                        }
                        continue
                    }

                    guard span.contentLength > 0 else { continue }
                    let firstByte = base[span.contentStart]

                    if firstByte == 0x23,
                       let sectionTitle = FrontmatterScanner.parseSectionTitle(in: buffer, span: span) {
                        if lastTaskIndex >= 0 && !pendingNotes.isEmpty {
                            Self.attachNotes(&tasks, at: lastTaskIndex, notes: &pendingNotes)
                        }
                        currentSectionIndex = rawSource.appendSection(sectionTitle)
                        sections.append(DocumentSection(title: sectionTitle, lineNumber: span.lineNumber))
                        parentStack.removeAll(keepingCapacity: true)
                        lastTaskIndex = -1
                        continue
                    }

                    if (firstByte == 0x2D || firstByte == 0x20) {
                        let prevCount = tasks.count
                        if TokenSliceParser.appendDirectTaskNode(
                            in: buffer, span: span, sectionIndex: currentSectionIndex,
                            rawSource: rawSource, tasks: &tasks, parentStack: &parentStack, cache: cache
                        ) {
                            if lastTaskIndex >= 0 && !pendingNotes.isEmpty {
                                Self.attachNotes(&tasks, at: lastTaskIndex, notes: &pendingNotes)
                            }
                            lastTaskIndex = prevCount
                            continue
                        }
                    }

                    if lastTaskIndex >= 0, let note = TokenSliceParser.parseNoteLine(in: buffer, span: span) {
                        pendingNotes.append(note)
                    }
                }
            }
            if lastTaskIndex >= 0 && !pendingNotes.isEmpty {
                Self.attachNotes(&tasks, at: lastTaskIndex, notes: &pendingNotes)
            }

            let lineEnding: LineEnding = (crlfCount > 0 && crlfCount >= lfCount) ? .crlf : .lf
            let fm = frontmatterClosed
                ? FrontmatterScanner.parseFrontmatter(in: buffer, spans: fmSpans)
                : FrontmatterResult(frontmatter: [:], rawFrontmatter: "", bodyStartSpanIndex: 0)
            let header = FrontmatterScanner.makeProjectHeader(
                projectPath: projectPath, frontmatter: fm, lineEnding: lineEnding
            )

            return ParsedDocument(
                header: header, sections: sections, tasks: tasks,
                lineCount: lineCount, lineEnding: lineEnding
            )
        }
    }

    public func applyPatches(_ patches: [TaskLinePatch], to utf8: Data) throws -> Data {
        try BottomUpBatchApplier.apply(patches, to: utf8)
    }

    public func generateAnchorID() -> AnchorID {
        generator.generate()
    }

    private static func attachNotes(_ tasks: inout [TaskNode], at index: Int, notes: inout [String]) {
        tasks[index] = tasks[index].replacingNotes(notes)
        notes = []
    }
}
