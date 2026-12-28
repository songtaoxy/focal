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
        #expect(result.specs.map(\.id) == ["all-tasks", "blocked-radar", "inbox-triage", "today-focus", "weekly-done"])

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

    @Test("Localized display titles, SF Symbols, and rule summaries preserve schema IDs and custom names")
    func localizedPresentationPreservesSchemaAndCustomTitles() {
        #expect(ViewSpec.defaultAllTasks.displayTitle == "全部任务")
        #expect(ViewSpec.defaultAllTasks.iconName == "tray.full")
        #expect(ViewSpec.defaultTodayFocus.displayTitle == "今日聚焦")
        #expect(ViewSpec.defaultInboxTriage.displayTitle == "收件箱分拣")
        #expect(ViewSpec.defaultBlockedRadar.displayTitle == "阻塞雷达")
        #expect(ViewSpec.defaultWeeklyDone.displayTitle == "本周已完成")

        for spec in ViewSpec.builtInDefaults {
            #expect(!spec.iconName.isEmpty)
            #expect(spec.ruleSummary.contains("分组："))
            #expect(spec.ruleSummary.contains("排序："))
        }

        let customToday = ViewSpec(id: "today-focus", title: "My Custom Today", columns: ["title"])
        #expect(customToday.displayTitle == "My Custom Today")
        #expect(customToday.id == "today-focus")

        let customUnknown = ViewSpec(id: "custom-sprint", title: "冲刺看板", columns: ["title"])
        #expect(customUnknown.displayTitle == "冲刺看板")
        #expect(!customUnknown.iconName.isEmpty)
    }

    @Test("Today Focus built-in default has no implicit grouping")
    func todayFocusDefaultHasNoImplicitGrouping() throws {
        #expect(ViewSpec.defaultTodayFocus.groupBy == .none)
        let compiled = try ViewQueryCompiler.compile(.defaultTodayFocus)
        #expect(compiled.groupBy == .none)
    }
}
