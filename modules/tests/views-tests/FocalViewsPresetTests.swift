import Foundation
import Testing
@testable import FocalCore

@Suite("FocalViewsPresetTests")
struct FocalViewsPresetTests {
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
    }
}
