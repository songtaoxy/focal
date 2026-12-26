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
}
