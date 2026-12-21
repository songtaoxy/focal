import Foundation
import Testing
@testable import FocalCore

@Suite("Focal M4 Recurrence Cloner & Cold Archiver Tests")
struct FocalRecurrenceArchiveTests {
    private static let codec = FocalCodec()

    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-m4-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Parses and deterministically advances all supported rec: rules")
    func parsesAndAdvancesRecurrenceRules() throws {
        let tuesday = try #require(FocalCalendarDate(isoString: "2026-12-22"))
        #expect(tuesday.isoWeekday == 2)

        let daily = try #require(RecurrenceRule.parse("daily"))
        #expect(daily.canonicalToken == "daily")
        #expect(daily.nextDate(from: tuesday).isoString == "2026-12-23")

        let weekly = try #require(RecurrenceRule.parse("rec:WEEKLY"))
        #expect(weekly.canonicalToken == "weekly")
        #expect(weekly.nextDate(from: tuesday).isoString == "2026-12-29")

        let weekdays = try #require(RecurrenceRule.parse("weekdays"))
        let friday = try #require(FocalCalendarDate(isoString: "2026-12-25"))
        let saturday = try #require(FocalCalendarDate(isoString: "2026-12-26"))
        let sunday = try #require(FocalCalendarDate(isoString: "2026-12-27"))
        #expect(weekdays.nextDate(from: tuesday).isoString == "2026-12-23")
        #expect(weekdays.nextDate(from: friday).isoString == "2026-12-28")
        #expect(weekdays.nextDate(from: saturday).isoString == "2026-12-28")
        #expect(weekdays.nextDate(from: sunday).isoString == "2026-12-28")

        let monthly = try #require(RecurrenceRule.parse("monthly"))
        let jan31NonLeap = try #require(FocalCalendarDate(isoString: "2026-01-31"))
        let jan31Leap = try #require(FocalCalendarDate(isoString: "2024-01-31"))
        #expect(monthly.nextDate(from: jan31NonLeap).isoString == "2026-02-28")
        #expect(monthly.nextDate(from: jan31Leap).isoString == "2024-02-29")

        let every3d = try #require(RecurrenceRule.parse("every:3d"))
        #expect(every3d.canonicalToken == "every:3d")
        #expect(every3d.nextDate(from: tuesday).isoString == "2026-12-25")

        let every2w = try #require(RecurrenceRule.parse("every:2w"))
        #expect(every2w.canonicalToken == "every:2w")
        #expect(every2w.nextDate(from: tuesday).isoString == "2027-01-05")
        #expect(every2w.nextDateString(from: "2026-12-22T09:00") == "2027-01-05T09:00")

        #expect(RecurrenceRule.parse("") == nil)
        #expect(RecurrenceRule.parse("every:0d") == nil)
        #expect(RecurrenceRule.parse("every:-2w") == nil)
        #expect(RecurrenceRule.parse("every:3x") == nil)
        #expect(RecurrenceRule.parse("quarterly") == nil)
    }

    @Test("Clones recurring task upward with unique anchor, resets status, advances due/defer, and keeps zero non-target diff")
    func clonesRecurringTaskLFAndUniqueAnchor() throws {
        let content = """
        ---
        title:Ops Routine
        ---

        ## Weekly
        - [ ] Untouched header task !p2 ^0a1b2c
        - [ ] Sync weekly metrics !p1 @ops due:2026-12-22 defer:2026-12-20 sched:2026-12-21 remind:2026-12-22T09:00 est:30m act:20m rec:weekly [team::core] ^1c2d3f
        - [ ] Untouched footer task ^2e3f4h
        """ + "\n"
        let original = Data(content.utf8)
        let targetAnchor = AnchorID(rawValue: "1c2d3f")!

        // First call returns the colliding original anchor to verify uniqueness retry.
        let candidates = [targetAnchor, AnchorID(rawValue: "9z8y7x")!]
        var callIndex = 0
        let result = try RecurrenceCloner.cloneOnComplete(
            anchorID: targetAnchor,
            completionDate: "2026-12-22",
            in: original,
            allocateAnchor: {
                let id = candidates[min(callIndex, candidates.count - 1)]
                callIndex += 1
                return id
            }
        )

        #expect(result.clonedAnchorID.rawValue == "9z8y7x")
        #expect(result.clonedAnchorID != result.originalAnchorID)
        #expect(result.rule == .weekly)
        #expect(result.nextDue == "2026-12-29")
        #expect(result.nextDefer == "2026-12-27")

        let origLines = original.split(separator: 0x0A, omittingEmptySubsequences: false)
        let newLines = result.patchedData.split(separator: 0x0A, omittingEmptySubsequences: false)
        #expect(newLines.count == origLines.count + 1)

        // Every line before the inserted clone and every line after the original completed line is byte-identical.
        #expect(Array(origLines[0..<6]) == Array(newLines[0..<6]))
        #expect(Array(origLines[7...]) == Array(newLines[8...]))

        let clonedText = String(decoding: newLines[6], as: UTF8.self)
        let completedText = String(decoding: newLines[7], as: UTF8.self)
        #expect(clonedText.hasPrefix("- [ ] Sync weekly metrics "))
        #expect(clonedText.contains("due:2026-12-29"))
        #expect(clonedText.contains("defer:2026-12-27"))
        #expect(clonedText.contains("sched:2026-12-28"))
        #expect(clonedText.contains("remind:2026-12-29T09:00"))
        #expect(clonedText.contains("rec:weekly"))
        #expect(clonedText.contains("est:30m"))
        #expect(!clonedText.contains("done:"))
        #expect(!clonedText.contains("act:"))
        #expect(clonedText.hasSuffix("^9z8y7x"))

        #expect(completedText.hasPrefix("- [x] Sync weekly metrics "))
        #expect(completedText.contains("done:2026-12-22"))
        #expect(completedText.contains("rec:weekly"))
        #expect(completedText.hasSuffix("^1c2d3f"))

        let reparsed = try Self.codec.parseDocument(utf8: result.patchedData, projectPath: "areas/work/ops.md")
        #expect(reparsed.tasks.count == 4)
        #expect(Set(reparsed.tasks.map(\.anchorID)).count == 4)
    }

    @Test("Preserves CRLF endings losslessly during recurrence clone and handles every:Nd/monthly")
    func clonesRecurringTaskCRLF() throws {
        let crlfText = [
            "---",
            "title: CRLF Rec",
            "---",
            "",
            "## Routine",
            "- [ ] Keep line endings ^0a1b2c",
            "- [ ] Monthly bill due:2026-01-31 defer:2026-01-28 rec:monthly ^3g4h5j",
            "- [ ] Last line ^4k5m6n",
        ].joined(separator: "\r\n") + "\r\n"
        let original = Data(crlfText.utf8)

        let result = try RecurrenceCloner.cloneOnComplete(
            anchorID: AnchorID(rawValue: "3g4h5j")!,
            completionDate: "2026-01-31",
            in: original
        )

        let doc = try Self.codec.parseDocument(utf8: result.patchedData, projectPath: "areas/personal/bills.md")
        #expect(doc.lineEnding == .crlf)
        #expect(result.nextDue == "2026-02-28")
        #expect(result.nextDefer == "2026-02-25")

        // Verify zero bare LF bytes were introduced.
        let bytes = Array(result.patchedData)
        for i in bytes.indices where bytes[i] == 0x0A {
            #expect(i > 0 && bytes[i - 1] == 0x0D)
        }
        // Untouched lines are byte-identical.
        let origLines = crlfText.components(separatedBy: "\r\n")
        let newLines = String(decoding: result.patchedData, as: UTF8.self).components(separatedBy: "\r\n")
        #expect(Array(origLines[0..<6]) == Array(newLines[0..<6]))
        #expect(Array(origLines[7...]) == Array(newLines[8...]))
    }

    @Test("Enforces ArchivePolicy schema roundtrip, 14-day boundary, excludedTags, and includePrivate")
    func archivePolicyEligibilityAndJSON() throws {
        let policy = ArchivePolicy(
            retentionDays: 14,
            archiveDir: "archive",
            excludedTags: ["@keep", "#Keep", "pinned"],
            includePrivate: false
        )
        let encoded = try policy.encodeJSON()
        let decoded = try ArchivePolicy.decodeJSON(encoded)
        #expect(decoded == policy)
        #expect(decoded.retentionDays == 14)
        #expect(decoded.archiveDir == "archive")
        #expect(decoded.excludedTags.count == 2)
        #expect(decoded.includePrivate == false)

        let ref = try #require(FocalCalendarDate(isoString: "2026-12-22"))

        func task(_ id: String, status: TaskStatus, done: String?, tags: [String] = [], isPrivate: Bool = false) -> TaskNode {
            TaskNode(
                anchorID: AnchorID(rawValue: id)!,
                projectPath: "areas/work/p.md",
                section: "S",
                lineNumber: 1,
                status: status,
                title: "Task \(id)",
                meta: InlineMeta(tags: tags, isPrivate: isPrivate, done: done),
                rawLine: ""
            )
        }

        // Exact 14-day boundary: 2026-12-08 is eligible (14d), 2026-12-09 is not (13d).
        #expect(policy.isEligible(task("0a1b2c", status: .done, done: "2026-12-08"), referenceDate: ref))
        #expect(policy.isEligible(task("0a1b2d", status: .canceled, done: "2026-12-01"), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2e", status: .done, done: "2026-12-09"), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2f", status: .todo, done: "2026-11-01"), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2g", status: .done, done: nil), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2h", status: .done, done: "2026-11-01", tags: ["@keep"]), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2j", status: .done, done: "2026-11-01", tags: ["@pinned"]), referenceDate: ref))
        #expect(!policy.isEligible(task("0a1b2k", status: .done, done: "2026-11-01", tags: ["#private"], isPrivate: true), referenceDate: ref))

        // Invalid paths/values are rejected.
        #expect(throws: ArchivePolicyError.self) {
            try ArchivePolicy(archiveDir: "../escape").validate()
        }
        #expect(throws: ArchivePolicyError.self) {
            try ArchivePolicy(retentionDays: -1).validate()
        }
    }

    @Test("Archives eligible done/canceled blocks atomically to archive/YYYY-MM.md with zero non-target diff and full SQLite reindex")
    func archivesAndReindexesStore() async throws {
        let repoRoot = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: repoRoot) }

        let sourceRel = "areas/work/roadmap.md"
        let sourceURL = repoRoot.appendingPathComponent(sourceRel)
        try FileManager.default.createDirectory(at: sourceURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let sourceLines = [
            "---",
            "title: Roadmap",
            "---",
            "",
            "## Backlog",
            "- [x] Ship M1 parser @core done:2026-12-01 ^0a1b2c",
            "  > Verified zero-regex scan.",
            "- [~] Legacy sync prototype done:2026-11-20 ^1c2d3f",
            "- [x] Recent task done:2026-12-15 ^2e3f4h",
            "- [ ] Active parent task ^3g4h5j",
            "  - [x] Old finished subtask done:2026-12-08 ^4k5m6n",
            "- [x] Completed parent with open child done:2026-11-01 ^5n6p7q",
            "  - [ ] Still open child ^6p7q8r",
            "- [x] Keep tagged task @pinned done:2026-11-01 ^7q8r9s",
        ]
        let originalData = Data((sourceLines.joined(separator: "\r\n") + "\r\n").utf8)
        try AtomicFileWriter.write(originalData, to: sourceURL)

        let dbURL = repoRoot.appendingPathComponent(".focal-index.sqlite")
        let store = try FocalTaskStore(databaseURL: dbURL)
        defer { Task { await store.close() } }

        let initialDoc = try Self.codec.parseDocument(utf8: originalData, projectPath: sourceRel)
        try await store.upsertDocument(initialDoc, fileMtime: 1.0, contentHash: "initial")

        let archiver = AutoArchiver(policy: ArchivePolicy(retentionDays: 14, archiveDir: "archive", excludedTags: ["@pinned"]))
        let refDate = try #require(FocalCalendarDate(isoString: "2026-12-22"))
        let results = try await archiver.archiveAndReindex(
            sourceProjectPaths: [sourceRel],
            repoRoot: repoRoot,
            store: store,
            referenceDate: refDate
        )

        #expect(results.count == 1)
        let archivedIDs = Set(results[0].archivedAnchorIDs.map(\.rawValue))
        #expect(archivedIDs == Set(["0a1b2c", "1c2d3f", "4k5m6n"]))
        #expect(results[0].touchedArchivePaths == ["archive/2026-11.md", "archive/2026-12.md"])

        // Verify untouched source lines are byte-for-byte identical (including CRLF).
        let updatedSourceData = try Data(contentsOf: sourceURL)
        let expectedKeptLines = [
            sourceLines[0], sourceLines[1], sourceLines[2], sourceLines[3], sourceLines[4],
            sourceLines[8], sourceLines[9], sourceLines[11], sourceLines[12], sourceLines[13],
        ].joined(separator: "\r\n") + "\r\n"
        #expect(updatedSourceData == Data(expectedKeptLines.utf8))

        // Verify archive files exist and contain moved notes/tasks.
        let novArchive = try String(contentsOf: repoRoot.appendingPathComponent("archive/2026-11.md"), encoding: .utf8)
        let decArchive = try String(contentsOf: repoRoot.appendingPathComponent("archive/2026-12.md"), encoding: .utf8)
        #expect(novArchive.contains("Legacy sync prototype"))
        #expect(novArchive.contains("^1c2d3f"))
        #expect(decArchive.contains("Ship M1 parser"))
        #expect(decArchive.contains("> Verified zero-regex scan."))
        #expect(decArchive.contains("^0a1b2c"))
        #expect(decArchive.contains("^4k5m6n"))

        // Verify SQLite full-repo queries reflect migrated locations.
        let movedDec = try #require(await store.fetchTask(anchorID: AnchorID(rawValue: "0a1b2c")!))
        #expect(movedDec.projectPath == "archive/2026-12.md")
        #expect(movedDec.notes == ["Verified zero-regex scan."])

        let movedNov = try #require(await store.fetchTask(anchorID: AnchorID(rawValue: "1c2d3f")!))
        #expect(movedNov.projectPath == "archive/2026-11.md")

        let keptRecent = try #require(await store.fetchTask(anchorID: AnchorID(rawValue: "2e3f4h")!))
        #expect(keptRecent.projectPath == sourceRel)

        let ftsHits = try await store.searchFTS(query: "prototype", limit: 10)
        #expect(ftsHits.contains(where: { $0.anchorID.rawValue == "1c2d3f" && $0.projectPath == "archive/2026-11.md" }))
    }
}
