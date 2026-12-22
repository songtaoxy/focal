import Foundation
import Testing
@testable import FocalCore

@Suite("FocalViewsUndoTests")
struct FocalViewsUndoTests {
    private func presetsURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("modules/fixtures/view-presets", isDirectory: true)
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-views-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Load all preset fixtures and compile")
    func loadAllPresetFixturesAndCompile() throws {
        let result = ViewSpecLoader().loadDirectory(at: presetsURL())
        #expect(!result.usedFallback)
        #expect(result.issues.isEmpty)
        #expect(result.specs.map(\.id) == ["blocked-radar", "inbox-triage", "today-focus", "weekly-done"])

        for spec in result.specs {
            let compiled = try ViewQueryCompiler.compile(spec)
            #expect(compiled.specID == spec.id)
            #expect(compiled.columns == spec.columns)
            #expect(compiled.showLeafRollup == spec.showLeafRollup)
            #expect(compiled.groupBy == spec.groupBy.asTaskGroupKey)
            #expect(compiled.sortBy == spec.sortBy)
        }
    }

    @Test("Isolate corrupt JSON and fall back cleanly")
    func corruptJSONIsolationAndFallback() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let loader = ViewSpecLoader()
        let validData = try ViewSpec.defaultTodayFocus.encode()
        try validData.write(to: dir.appendingPathComponent("a-valid.json"))
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("b-corrupt.json"))
        let badVer = #"{"schemaVersion":99,"id":"bad-ver","title":"Bad","filter":{},"groupBy":"none","sortBy":"due","columns":["title"],"showLeafRollup":false}"#
        try Data(badVer.utf8).write(to: dir.appendingPathComponent("c-bad-version.json"))
        try validData.write(to: dir.appendingPathComponent("d-dup.json"))

        let partial = loader.loadDirectory(at: dir)
        #expect(!partial.usedFallback)
        #expect(partial.specs.map(\.id) == ["today-focus"])
        #expect(partial.issues.count == 3)

        let badDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: badDir) }
        try Data("[]".utf8).write(to: badDir.appendingPathComponent("broken.json"))
        let fallback = loader.loadDirectory(at: badDir)
        #expect(fallback.usedFallback)
        #expect(fallback.specs.count == ViewSpec.builtInDefaults.count)
        #expect(fallback.issues.count == 1)

        let missing = loader.loadDirectory(at: dir.appendingPathComponent("does-not-exist"))
        #expect(missing.usedFallback)
        #expect(missing.specs == ViewSpec.builtInDefaults)
    }

    @Test("Validate rejects invalid view spec fields")
    func viewSpecValidationRejectsInvalidFields() {
        #expect(throws: ViewSpecError.self) { try ViewSpec(id: "Bad_ID", title: "Ok", columns: ["title"]).validate() }
        #expect(throws: ViewSpecError.self) { try ViewSpec(id: "ok", title: "   ", columns: ["title"]).validate() }
        #expect(throws: ViewSpecError.self) { try ViewSpec(id: "ok", title: "Ok", columns: []).validate() }
        #expect(throws: ViewSpecError.self) { try ViewSpec(id: "ok", title: "Ok", columns: ["title", "title"]).validate() }
        #expect(throws: ViewSpecError.self) { try ViewSpec(schemaVersion: 2, id: "ok", title: "Ok", columns: ["title"]).validate() }
        let badGroup = #"{"schemaVersion":1,"id":"bad-group","title":"Bad","filter":{},"groupBy":"custom:bad name","sortBy":"due","columns":["title"],"showLeafRollup":true}"#
        #expect(throws: ViewSpecError.self) { try ViewSpec.decode(from: Data(badGroup.utf8)) }
    }

    @Test("Compile and execute presets against FocalTaskStore")
    func compileAndExecutePresetsAgainstTaskStore() async throws {
        let codec = FocalCodec()
        let store = try FocalTaskStore(path: ":memory:")
        let projectMD = """
        ---
        title: Alpha
        ---
        ## Sprint
        - [ ] Ship schema !p0 due:2026-12-25 est:30m [module:: views] ^aa0001
          - [-] Implement loader !p1 due:2026-12-24 est:20m [module:: views] ^aa0002
        - [!] Await review !p0 due:2026-12-23 est:15m [module:: sync] ^aa0003
        - [x] Draft RFC !p2 due:2026-12-20 est:10m act:15m [module:: docs] ^aa0004
        - [ ] Private note !p3 #private [module:: sec] ^aa0005
        """
        let inboxMD = "## Capture\n- [ ] Triage clip !p1 @inbox [module:: inbox] ^bb0001\n"
        try await store.upsertDocument(codec.parseDocument(utf8: Data(projectMD.utf8), projectPath: "areas/work/alpha.md"), fileMtime: 1.0, contentHash: "h1")
        try await store.upsertDocument(codec.parseDocument(utf8: Data(inboxMD.utf8), projectPath: "inbox/capture.md"), fileMtime: 1.0, contentHash: "h2")

        let today = try await ViewQueryCompiler.execute(.defaultTodayFocus, on: store)
        #expect(today.grid.tasks.count == 5)
        #expect(today.effectiveTotalRollup != nil)
        #expect(!today.effectiveGroups.isEmpty)

        let inbox = try await ViewQueryCompiler.execute(.defaultInboxTriage, on: store)
        #expect(inbox.grid.tasks.map(\.anchorID.rawValue) == ["bb0001"])
        #expect(inbox.effectiveTotalRollup == nil)
        #expect(inbox.effectiveGroups.isEmpty)

        let blocked = try await ViewQueryCompiler.execute(.defaultBlockedRadar, on: store)
        #expect(blocked.grid.tasks.map(\.anchorID.rawValue) == ["aa0003"])
        let done = try await ViewQueryCompiler.execute(.defaultWeeklyDone, on: store)
        #expect(done.grid.tasks.map(\.anchorID.rawValue) == ["aa0004"])

        let customSpec = ViewSpec(
            id: "by-module", title: "By Module",
            filter: ViewFilterSpec(includePrivate: false),
            groupBy: .custom("module"), sortBy: .priority,
            columns: ["status", "title", "module"], showLeafRollup: true
        )
        let customSnap = try await ViewQueryCompiler.execute(customSpec, on: store)
        #expect(!customSnap.grid.tasks.contains { $0.anchorID.rawValue == "aa0005" })
        #expect(!customSnap.effectiveGroups.isEmpty)
    }

    @Test("Path C inbox triage matches inbox/, legacy trailing slash, and directory boundaries")
    func pathCInboxTriageAndPrefixBoundaries() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        try FocalWorkspaceInitializer.initialize(at: root)

        let files: [(String, String)] = [
            ("inbox/md--v3n1am.md", "---\nid: v3n1am\ntitle: Inbox note\nstatus: todo\n---\n"),
            ("inbox/sub/nested--s1b2c3.md", "---\nid: s1b2c3\ntitle: Nested inbox note\nstatus: todo\n---\n"),
            ("areas/a/task--a00001.md", "---\nid: a00001\ntitle: Area A\nstatus: todo\n---\n"),
            ("areas/ab/task--ab0001.md", "---\nid: ab0001\ntitle: Area AB\nstatus: todo\n---\n"),
        ]
        let fm = FileManager.default
        for (relPath, content) in files {
            let fileURL = root.appendingPathComponent(relPath)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: fileURL)
        }

        let repo = TaskFileRepository(repoRoot: root)
        let store = try FocalTaskStore(path: ":memory:")
        let indexedCount = try await store.syncPathCRepository(repo.scanRepository())
        #expect(indexedCount == 4)

        let codec = FocalCodec()
        try await store.upsertDocument(
            codec.parseDocument(utf8: Data("- [ ] Sibling inbox prefix ^a1b2c3\n".utf8), projectPath: "inbox-archive"),
            fileMtime: 1.0,
            contentHash: "h-sibling"
        )

        let inboxPreset = try await ViewQueryCompiler.execute(.defaultInboxTriage, on: store)
        #expect(Set(inboxPreset.grid.tasks.map(\.anchorID.rawValue)) == ["v3n1am", "s1b2c3"])

        let legacySlashSpec = ViewSpec(
            id: "inbox-legacy",
            title: "Inbox Legacy",
            filter: ViewFilterSpec(statuses: [.todo], projectPathPrefix: "inbox/", includePrivate: true),
            groupBy: .project,
            sortBy: .lineOrder,
            columns: ["status", "title", "project"],
            showLeafRollup: false
        )
        let legacySlash = try await ViewQueryCompiler.execute(legacySlashSpec, on: store)
        #expect(Set(legacySlash.grid.tasks.map(\.anchorID.rawValue)) == ["v3n1am", "s1b2c3"])

        let areaASpec = ViewSpec(
            id: "area-a",
            title: "Area A",
            filter: ViewFilterSpec(statuses: [.todo], projectPathPrefix: "/areas/a/", includePrivate: true),
            groupBy: .project,
            sortBy: .lineOrder,
            columns: ["status", "title", "project"],
            showLeafRollup: false
        )
        let areaA = try await ViewQueryCompiler.execute(areaASpec, on: store)
        #expect(areaA.grid.tasks.map(\.anchorID.rawValue) == ["a00001"])

        try await store.upsertDocument(
            codec.parseDocument(utf8: Data("- [ ] Legacy doc task ^aa0099\n".utf8), projectPath: "areas/work/alpha.md"),
            fileMtime: 1.0,
            contentHash: "h-legacy-md"
        )
        try await store.upsertDocument(
            codec.parseDocument(utf8: Data("- [ ] Other doc task ^aa0098\n".utf8), projectPath: "areas/work/alpha-extra.md"),
            fileMtime: 1.0,
            contentHash: "h-legacy-md2"
        )
        let mdPrefixSpec = ViewSpec(
            id: "legacy-md",
            title: "Legacy MD",
            filter: ViewFilterSpec(statuses: [.todo], projectPathPrefix: "areas/work/alpha.md", includePrivate: true),
            groupBy: .project,
            sortBy: .lineOrder,
            columns: ["status", "title", "project"],
            showLeafRollup: false
        )
        let mdPrefix = try await ViewQueryCompiler.execute(mdPrefixSpec, on: store)
        #expect(mdPrefix.grid.tasks.map(\.anchorID.rawValue) == ["aa0099"])
    }

    @Test("Multi-step undo/redo byte exact with CRLF and anchors")
    func multiStepUndoRedoByteExactWithCRLFAndAnchors() throws {
        let codec = FocalCodec()
        let original = Data((
            "---\r\ntitle: Demo\r\n---\r\n## Work\r\n" +
            "- [ ] Parent task !p1 due:2026-12-28 ^ab12cd\r\n" +
            "  - [ ] Child task !p2 [module:: ui] ^ef34gh\r\n" +
            "  > Preserve this note verbatim\r\n" +
            "- [ ] Untouched row !p3 ^jk56mn\r\n"
        ).utf8)
        let parentID = try #require(AnchorID(rawValue: "ab12cd"))
        let childID = try #require(AnchorID(rawValue: "ef34gh"))
        let journal0 = ByteUndoJournal(maxCapacity: 10, coalesceWindowSeconds: 0.75)

        let step1 = try journal0.applyAndRecord(
            patches: [TaskLinePatch(anchorID: parentID, newStatus: .doing, newPriority: .p0)],
            to: original, filePath: "areas/work/demo.md", scope: "grid",
            timestamp: 100.0, label: "parent doing p0", codec: codec
        )
        let step2 = try step1.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: childID, newStatus: .done, newTitle: "Child finished", customColumnUpdates: ["module": "core"])],
            to: step1.updatedDocument, filePath: "areas/work/demo.md", scope: "grid",
            timestamp: 105.0, label: "child done", codec: codec
        )
        #expect(step2.journal.undoCount == 2)
        assertUntouchedLinesEqual(original: original, candidate: step2.updatedDocument, touched: ["ab12cd", "ef34gh"])

        let inv1 = step1.journal.generateInversePatches(for: step1.entry, codec: codec)
        #expect(inv1.first?.newStatus == .todo)
        #expect(inv1.first?.newPriority == .p1)

        let undo2 = try #require(try step2.journal.applyUndo(to: step2.updatedDocument))
        #expect(undo2.document == step1.updatedDocument)
        let undo1 = try #require(try undo2.journal.applyUndo(to: undo2.document))
        #expect(undo1.document == original)
        #expect(undo1.journal.redoCount == 2)

        let redo1 = try #require(try undo1.journal.applyRedo(to: undo1.document))
        #expect(redo1.document == step1.updatedDocument)
        let redo2 = try #require(try redo1.journal.applyRedo(to: redo1.document))
        #expect(redo2.document == step2.updatedDocument)
        #expect(!redo2.journal.canRedo)
    }

    @Test("Coalescing, max capacity, scoping, and redo clear")
    func coalescingCapacityScopeAndRedoClear() throws {
        let codec = FocalCodec()
        let anchorA = try #require(AnchorID(rawValue: "aa11bb"))
        let anchorB = try #require(AnchorID(rawValue: "cc22dd"))
        let doc = Data("- [ ] Alpha !p2 ^aa11bb\n- [ ] Beta !p2 due:2026-12-31 ^cc22dd\n".utf8)
        let journal = ByteUndoJournal(maxCapacity: 2, coalesceWindowSeconds: 1.0)

        let r1 = try journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newTitle: "Alpha 1")],
            to: doc, filePath: "a.md", scope: "editor", timestamp: 10.0, codec: codec
        )
        let r2 = try r1.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newTitle: "Alpha 2")],
            to: r1.updatedDocument, filePath: "a.md", scope: "editor", timestamp: 10.4, codec: codec
        )
        #expect(r2.journal.undoCount == 1)
        let undone = try #require(try r2.journal.applyUndo(to: r2.updatedDocument))
        #expect(undone.document == doc)

        let branch = try undone.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorB, newPriority: .p0, clearDue: true)],
            to: doc, filePath: "b.md", scope: "grid", timestamp: 20.0, codec: codec
        )
        #expect(branch.journal.redoCount == 0)
        let invB = branch.journal.generateInversePatches(for: branch.entry, codec: codec)
        #expect(invB.first?.newPriority == .p2)
        #expect(invB.first?.newDue == "2026-12-31")
        #expect(!branch.journal.canUndo(filePath: "a.md", scope: "editor"))
        #expect(branch.journal.canUndo(filePath: "b.md", scope: "grid"))

        let r3 = try branch.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newStatus: .doing)],
            to: branch.updatedDocument, filePath: "a.md", scope: "s1", timestamp: 30.0, codec: codec
        )
        let r4 = try r3.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newStatus: .done)],
            to: r3.updatedDocument, filePath: "a.md", scope: "s2", timestamp: 40.0, codec: codec
        )
        #expect(r4.journal.undoCount == 2)
        #expect(r4.journal.undoEntries.map(\.scope) == ["s1", "s2"])
    }

    @Test("Anchor removal rejected in undo slice")
    func anchorRemovalRejectedInUndoSlice() throws {
        let anchor = try #require(AnchorID(rawValue: "zz99xx"))
        let doc = Data("- [ ] Keep anchor ^zz99xx\n".utf8)
        let bad = ByteLineSlice(
            anchorID: anchor, lineNumber: 1, contentStart: 0, contentEnd: doc.count - 1,
            hasCRLF: false, beforeBytes: Data("- [ ] Stripped".utf8), afterBytes: Data("- [ ] Keep anchor ^zz99xx".utf8)
        )
        #expect(throws: CodecError.anchorRemovalForbidden(anchor)) {
            _ = try ByteUndoJournal.applySlices([bad], to: doc, useAfter: false)
        }
    }

    private func assertUntouchedLinesEqual(original: Data, candidate: Data, touched: Set<String>) {
        let origLines = splitLines(original), candLines = splitLines(candidate)
        #expect(origLines.count == candLines.count)
        for (orig, cand) in zip(origLines, candLines) {
            let text = String(decoding: orig, as: UTF8.self)
            if !touched.contains(where: { text.contains("^\($0)") }) {
                #expect(orig == cand, "Untouched line mutated: \(text)")
            }
        }
    }

    private func splitLines(_ data: Data) -> [Data] {
        var lines: [Data] = [], start = data.startIndex
        for idx in data.indices where data[idx] == 0x0A {
            let next = data.index(after: idx)
            lines.append(data[start..<next]); start = next
        }
        if start < data.endIndex { lines.append(data[start..<data.endIndex]) }
        return lines
    }
}
