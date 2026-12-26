import Foundation

/// A contiguous byte block representing a task (and its attached notes / eligible subtree) to archive.
public struct ArchiveTaskBlock: Sendable, Equatable {
    public let rootAnchorID: AnchorID
    public let includedAnchorIDs: [AnchorID]
    public let sourceProjectPath: String
    public let archiveRelativePath: String
    public let monthKey: String
    public let lineRange: Range<Int>
    public let byteRange: Range<Int>
    public let rawBytes: Data
}

/// Pure, side-effect-free migration plan produced by `AutoArchiver.buildPlan`.
public struct ArchivePlan: Sendable, Equatable {
    public let sourceProjectPath: String
    public let blocks: [ArchiveTaskBlock]
    public let updatedSourceData: Data
    public let additionsByArchivePath: [String: Data]

    public var isEmpty: Bool { blocks.isEmpty }
    public var archivedAnchorIDs: [AnchorID] { blocks.flatMap(\.includedAnchorIDs) }
}

/// Result summary after atomically writing source and monthly archive files.
public struct ArchiveExecutionResult: Sendable, Equatable {
    public let sourceProjectPath: String
    public let archivedAnchorIDs: [AnchorID]
    public let touchedArchivePaths: [String]
}

/// Headless cold-archiving engine migrating aged done/canceled tasks to `<archiveDir>/YYYY-MM.md`.
public struct AutoArchiver: Sendable {
    public let policy: ArchivePolicy
    private let codec: FocalCodec

    public init(policy: ArchivePolicy = .default, codec: FocalCodec = FocalCodec()) {
        self.policy = policy
        self.codec = codec
    }

    /// Scans `sourceData` and builds a byte-exact archive plan leaving all non-archived lines diff-zero.
    public func buildPlan(
        sourceData: Data, sourceProjectPath: String, referenceDate: FocalCalendarDate
    ) throws -> ArchivePlan {
        try policy.validate()
        let document = try codec.parseDocument(utf8: sourceData, projectPath: sourceProjectPath)
        let eligibleByAnchor = Dictionary(uniqueKeysWithValues: document.tasks.compactMap { task -> (AnchorID, FocalCalendarDate)? in
            guard policy.isEligible(task, referenceDate: referenceDate), let doneDate = policy.completionDate(for: task) else { return nil }
            return (task.anchorID, doneDate)
        })
        let empty = ArchivePlan(sourceProjectPath: sourceProjectPath, blocks: [], updatedSourceData: sourceData, additionsByArchivePath: [:])
        guard !eligibleByAnchor.isEmpty else { return empty }

        let entries = scanTaskEntries(in: sourceData)
        guard !entries.isEmpty else { return empty }

        var blocks: [ArchiveTaskBlock] = []
        var idx = 0
        while idx < entries.count {
            let entry = entries[idx]
            guard let rootDoneDate = eligibleByAnchor[entry.anchorID] else { idx += 1; continue }

            var subtreeEnd = idx
            while subtreeEnd + 1 < entries.count,
                  entries[subtreeEnd + 1].sectionID == entry.sectionID,
                  entries[subtreeEnd + 1].indentLevel > entry.indentLevel {
                subtreeEnd += 1
            }
            // Keep parent in place so active/ineligible descendants are never orphaned.
            guard (idx...subtreeEnd).allSatisfy({ eligibleByAnchor[entries[$0].anchorID] != nil }) else {
                idx += 1
                continue
            }

            let startByte = entry.startByte, endByte = entries[subtreeEnd].endByte
            blocks.append(ArchiveTaskBlock(
                rootAnchorID: entry.anchorID,
                includedAnchorIDs: entries[idx...subtreeEnd].map(\.anchorID),
                sourceProjectPath: sourceProjectPath,
                archiveRelativePath: policy.archiveRelativePath(for: rootDoneDate),
                monthKey: rootDoneDate.monthKey,
                lineRange: entry.startLine..<(entries[subtreeEnd].endLine + 1),
                byteRange: startByte..<endByte,
                rawBytes: sourceData.subdata(in: startByte..<endByte)
            ))
            idx = subtreeEnd + 1
        }
        guard !blocks.isEmpty else { return empty }

        var updatedSource = Data()
        updatedSource.reserveCapacity(sourceData.count)
        var cursor = 0
        for block in blocks {
            if cursor < block.byteRange.lowerBound { updatedSource.append(sourceData[cursor..<block.byteRange.lowerBound]) }
            cursor = block.byteRange.upperBound
        }
        if cursor < sourceData.count { updatedSource.append(sourceData[cursor..<sourceData.count]) }

        var groupedAdditions: [String: Data] = [:]
        for block in blocks {
            var buf = groupedAdditions[block.archiveRelativePath] ?? Data()
            buf.append(block.rawBytes)
            if buf.last != 0x0A { buf.append(0x0A) }
            groupedAdditions[block.archiveRelativePath] = buf
        }
        return ArchivePlan(sourceProjectPath: sourceProjectPath, blocks: blocks, updatedSourceData: updatedSource, additionsByArchivePath: groupedAdditions)
    }

    /// Atomically commits monthly archive appends first, then removes archived blocks from source.
    public func applyPlan(_ plan: ArchivePlan, repoRoot: URL, fileManager: FileManager = .default) throws -> ArchiveExecutionResult {
        try policy.validate()
        guard !plan.isEmpty else {
            return ArchiveExecutionResult(sourceProjectPath: plan.sourceProjectPath, archivedAnchorIDs: [], touchedArchivePaths: [])
        }
        let sourceURL = repoRoot.appendingPathComponent(try AtomicFileWriter.validateRelativePath(plan.sourceProjectPath))
        let sortedArchivePaths = plan.additionsByArchivePath.keys.sorted()

        for relArchive in sortedArchivePaths {
            let archiveURL = repoRoot.appendingPathComponent(try AtomicFileWriter.validateRelativePath(relArchive))
            let monthKey = archiveURL.deletingPathExtension().lastPathComponent
            let existing = (try? Data(contentsOf: archiveURL)) ?? Data()
            let merged = mergeArchiveFile(existing: existing, addition: plan.additionsByArchivePath[relArchive] ?? Data(), sourceProjectPath: plan.sourceProjectPath, monthKey: monthKey)
            try AtomicFileWriter.write(merged, to: archiveURL, fileManager: fileManager)
        }
        try AtomicFileWriter.write(plan.updatedSourceData, to: sourceURL, fileManager: fileManager)
        return ArchiveExecutionResult(sourceProjectPath: plan.sourceProjectPath, archivedAnchorIDs: plan.archivedAnchorIDs, touchedArchivePaths: sortedArchivePaths)
    }

    /// Scans, atomically archives, and reindexes updated sources + archive files inside a `TaskStorePort`.
    public func archiveAndReindex(
        sourceProjectPaths: [String], repoRoot: URL, store: any TaskStorePort,
        referenceDate: FocalCalendarDate, fileManager: FileManager = .default
    ) async throws -> [ArchiveExecutionResult] {
        var results: [ArchiveExecutionResult] = []
        var archivePathsToIndex: Set<String> = []

        for sourceRel in sourceProjectPaths {
            let safeRel = try AtomicFileWriter.validateRelativePath(sourceRel)
            let sourceURL = repoRoot.appendingPathComponent(safeRel)
            let data = try Data(contentsOf: sourceURL)
            let plan = try buildPlan(sourceData: data, sourceProjectPath: safeRel, referenceDate: referenceDate)
            guard !plan.isEmpty else { continue }

            let exec = try applyPlan(plan, repoRoot: repoRoot, fileManager: fileManager)
            let updatedDoc = try codec.parseDocument(utf8: plan.updatedSourceData, projectPath: safeRel)
            try await store.upsertDocument(updatedDoc, fileMtime: Self.fileMtime(at: sourceURL, fileManager: fileManager), contentHash: Self.fnv1aHex(plan.updatedSourceData))
            archivePathsToIndex.formUnion(exec.touchedArchivePaths)
            results.append(exec)
        }

        for archiveRel in archivePathsToIndex.sorted() {
            let archiveURL = repoRoot.appendingPathComponent(archiveRel)
            let archiveData = try Data(contentsOf: archiveURL)
            let archiveDoc = try codec.parseDocument(utf8: archiveData, projectPath: archiveRel)
            try await store.upsertDocument(archiveDoc, fileMtime: Self.fileMtime(at: archiveURL, fileManager: fileManager), contentHash: Self.fnv1aHex(archiveData))
        }
        return results
    }

    private struct ScannedTaskEntry {
        let anchorID: AnchorID, indentLevel: Int, sectionID: Int, startLine: Int
        var endLine: Int
        let startByte: Int
        var endByte: Int
    }

    private func scanTaskEntries(in data: Data) -> [ScannedTaskEntry] {
        data.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            var entries: [ScannedTaskEntry] = []
            var inFrontmatter = false, frontmatterClosed = false, sectionID = 0
            var activeIndex: Int?

            UTF8LineScanner.scanLines(in: buffer) { span in
                let trimmed = UTF8LineScanner.trimASCIIWhitespace(in: buffer, start: span.contentStart, end: span.contentEnd)
                let isFence = trimmed.end - trimmed.start == 3 &&
                    buffer[trimmed.start] == 0x2D && buffer[trimmed.start + 1] == 0x2D && buffer[trimmed.start + 2] == 0x2D
                if span.lineNumber == 1 && isFence { inFrontmatter = true; return }
                if inFrontmatter && !frontmatterClosed { if isFence { frontmatterClosed = true }; return }

                if trimmed.end - trimmed.start >= 3 &&
                   buffer[trimmed.start] == 0x23 && buffer[trimmed.start + 1] == 0x23 && buffer[trimmed.start + 2] == 0x20 {
                    sectionID += 1; activeIndex = nil; return
                }
                if let parsed = TokenSliceParser.parseTaskLine(in: buffer, span: span) {
                    entries.append(ScannedTaskEntry(
                        anchorID: parsed.anchorID, indentLevel: parsed.indentLevel, sectionID: sectionID,
                        startLine: span.lineNumber, endLine: span.lineNumber, startByte: span.contentStart, endByte: span.lineEnd
                    ))
                    activeIndex = entries.count - 1
                } else if let idx = activeIndex, trimmed.start < trimmed.end, buffer[trimmed.start] == 0x3E {
                    entries[idx].endLine = span.lineNumber; entries[idx].endByte = span.lineEnd
                } else {
                    activeIndex = nil
                }
            }
            return entries
        }
    }

    private func mergeArchiveFile(existing: Data, addition: Data, sourceProjectPath: String, monthKey: String) -> Data {
        let heading = "## \(sourceProjectPath)"
        if existing.isEmpty {
            var out = Data("---\ntitle: Archive \(monthKey)\ntype: archive\n---\n\n\(heading)\n".utf8)
            out.append(addition)
            return out
        }
        let lastHeading = existing.withUnsafeBytes { raw -> String? in
            let buf = raw.bindMemory(to: UInt8.self)
            var found: String?
            UTF8LineScanner.scanLines(in: buf) { span in
                let t = UTF8LineScanner.trimASCIIWhitespace(in: buf, start: span.contentStart, end: span.contentEnd)
                if t.end - t.start >= 3 && buf[t.start] == 0x23 && buf[t.start + 1] == 0x23 && buf[t.start + 2] == 0x20 {
                    found = UTF8LineScanner.decodeValidatedString(in: buf, start: t.start, end: t.end)
                }
            }
            return found
        }
        var out = existing
        if out.last != 0x0A { out.append(0x0A) }
        if lastHeading != heading { out.append(contentsOf: "\n\(heading)\n".utf8) }
        out.append(addition)
        return out
    }

    private static func fileMtime(at url: URL, fileManager: FileManager) -> Double {
        ((try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    private static func fnv1aHex(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash ^= UInt64(byte); hash &*= 0x0100_0000_01b3 }
        return String(format: "%016llx", hash)
    }
}
