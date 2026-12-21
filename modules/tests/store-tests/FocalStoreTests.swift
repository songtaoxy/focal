import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Wave 1B Native SQLite Store Tests")
struct FocalStoreTests {
    private static func makeTempDBURL(name: String = UUID().uuidString) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-store-tests-\(name)", isDirectory: true)
            .appendingPathComponent("index.sqlite")
    }

    private static func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private static func makeSampleDocument() -> ParsedDocument {
        let path = "areas/work/store-engine.md"
        let header = ProjectHeader(
            area: "work",
            slug: "store-engine",
            relativePath: path,
            title: "Store Engine",
            frontmatter: ["owner": "core-team"]
        )
        let root = AnchorID(rawValue: "000001")!
        let mid = AnchorID(rawValue: "000002")!
        let leafA = AnchorID(rawValue: "000003")!
        let leafB = AnchorID(rawValue: "000004")!
        let priv = AnchorID(rawValue: "000005")!

        let tasks: [TaskNode] = [
            TaskNode(
                anchorID: root, projectPath: path, section: "Engine", lineNumber: 10,
                indentLevel: 0, parentAnchorID: nil, status: .doing,
                title: "设计核心架构 WAL 存储引擎",
                notes: ["Enable 256MB mmap and cache_size=-32000"],
                meta: InlineMeta(
                    priority: .p0, tags: ["@core"], due: "2026-12-25",
                    estimatedMinutes: 300, actualMinutes: 180,
                    customColumns: ["module": "store", "owner": "song"]
                )
            ),
            TaskNode(
                anchorID: mid, projectPath: path, section: "Engine", lineNumber: 11,
                indentLevel: 1, parentAnchorID: root, status: .todo,
                title: "实现预编译语句缓存",
                meta: InlineMeta(
                    priority: .p1, tags: ["@core"], due: "2026-12-24",
                    estimatedMinutes: 120, actualMinutes: 60,
                    customColumns: ["module": "store", "owner": "lin"]
                )
            ),
            TaskNode(
                anchorID: leafA, projectPath: path, section: "Engine", lineNumber: 12,
                indentLevel: 2, parentAnchorID: mid, status: .done,
                title: "Write PreparedStmtCache reuse test",
                notes: ["验证 sqlite3_reset 与 clear_bindings"],
                meta: InlineMeta(
                    priority: .p1, tags: ["@core", "@perf"], due: "2026-12-23", done: "2026-12-23",
                    estimatedMinutes: 45, actualMinutes: 35,
                    customColumns: ["module": "store", "owner": "lin"]
                )
            ),
            TaskNode(
                anchorID: leafB, projectPath: path, section: "Engine", lineNumber: 13,
                indentLevel: 1, parentAnchorID: root, status: .todo,
                title: "接入 FTS5 中英文混合分词索引",
                meta: InlineMeta(
                    priority: .p2, tags: ["@search"], due: "2026-12-26",
                    estimatedMinutes: 60, actualMinutes: 20,
                    customColumns: ["module": "search", "owner": "song"]
                )
            ),
            TaskNode(
                anchorID: priv, projectPath: path, section: "Private", lineNumber: 20,
                indentLevel: 0, parentAnchorID: nil, status: .done,
                title: "本地密钥备份",
                meta: InlineMeta(
                    priority: .p0, tags: ["#private"], isPrivate: true,
                    estimatedMinutes: 15, actualMinutes: 10
                )
            ),
        ]
        return ParsedDocument(
            header: header,
            sections: [DocumentSection(title: "Engine", lineNumber: 9), DocumentSection(title: "Private", lineNumber: 19)],
            tasks: tasks,
            lineCount: 25,
            lineEnding: .lf
        )
    }

    @Test("Configures WAL mode, schema version, and CRUD round-trip")
    func walSchemaAndCRUD() async throws {
        let dbURL = Self.makeTempDBURL()
        defer { Self.cleanup(dbURL) }

        let store = try FocalTaskStore(databaseURL: dbURL)

        #expect(try await store.journalMode().lowercased() == "wal")
        #expect(try await store.schemaVersion() == SchemaMigrations.currentVersion)

        let doc = Self.makeSampleDocument()
        try await store.upsertDocument(doc, fileMtime: 100.0, contentHash: "hash-v1")

        let fetched = try #require(await store.fetchTask(anchorID: AnchorID(rawValue: "000003")!))
        #expect(fetched.status == .done)
        #expect(fetched.meta.priority == .p1)
        #expect(fetched.meta.tags == ["@core", "@perf"])
        #expect(fetched.meta.estimatedMinutes == 45)
        #expect(fetched.meta.actualMinutes == 35)
        #expect(fetched.meta.customColumns["module"] == "store")
        #expect(fetched.notes == ["验证 sqlite3_reset 与 clear_bindings"])

        // Delete cascades tasks, task_meta, and task_fts
        try await store.deleteDocument(projectPath: doc.header.relativePath)
        #expect(try await store.fetchTask(anchorID: AnchorID(rawValue: "000003")!) == nil)
        let afterDelete = try await store.queryGrid(filter: .all, groupBy: .status, sortBy: .lineOrder)
        #expect(afterDelete.tasks.isEmpty)
        #expect(afterDelete.totalRollup.totalCount == 0)
        #expect(try await store.searchFTS(query: "WAL", limit: 10).isEmpty)

        await store.close()
    }

    @Test("Incremental upsert skips unchanged mtime/hash and replaces changed documents")
    func incrementalUpsertBehavior() async throws {
        let store = try FocalTaskStore(path: ":memory:")
        let doc = Self.makeSampleDocument()

        let firstWrite = try await store.upsertDocumentIfChanged(doc, fileMtime: 100.5, contentHash: "abc")
        #expect(firstWrite == true)

        let skipped = try await store.upsertDocumentIfChanged(doc, fileMtime: 100.5, contentHash: "abc")
        #expect(skipped == false)

        let trimmedDoc = ParsedDocument(
            header: doc.header,
            sections: doc.sections,
            tasks: Array(doc.tasks.prefix(2)),
            lineCount: 15,
            lineEnding: .lf
        )
        let changedWrite = try await store.upsertDocumentIfChanged(trimmedDoc, fileMtime: 101.0, contentHash: "def")
        #expect(changedWrite == true)

        let snap = try await store.queryGrid(filter: .all, groupBy: .none, sortBy: .lineOrder)
        #expect(snap.tasks.count == 2)
        #expect(try await store.fetchTask(anchorID: AnchorID(rawValue: "000003")!) == nil)
        // With child 000003 removed, 000002 becomes a leaf!
        #expect(snap.totalRollup.leafCount == 1)
        #expect(snap.totalRollup.estimatedMinutesSum == 120)
    }

    @Test("Leaf-only rollup prevents double counting across 3-level hierarchy and cross-status groups")
    func leafOnlyRollupCorrectness() async throws {
        let store = try FocalTaskStore(path: ":memory:")
        let doc = Self.makeSampleDocument()
        try await store.upsertDocument(doc, fileMtime: 1.0, contentHash: "h1")

        // Leaves are 000003 (est=45, act=35, done), 000004 (est=60, act=20, todo), 000005 (est=15, act=10, done, private)
        let snap = try await store.queryGrid(filter: .all, groupBy: .status, sortBy: .priority)
        #expect(snap.totalRollup.totalCount == 5)
        #expect(snap.totalRollup.leafCount == 3)
        #expect(snap.totalRollup.doneLeafCount == 2)
        #expect(snap.totalRollup.estimatedMinutesSum == 120) // 45 + 60 + 15 (root 300 & mid 120 excluded)
        #expect(snap.totalRollup.actualMinutesSum == 65)     // 35 + 20 + 10 (root 180 & mid 60 excluded)

        let doingGroup = try #require(snap.groups.first(where: { $0.groupLabel == "doing" }))
        #expect(doingGroup.totalCount == 1)
        #expect(doingGroup.leafCount == 0)
        #expect(doingGroup.estimatedMinutesSum == 0)

        let doneGroup = try #require(snap.groups.first(where: { $0.groupLabel == "done" }))
        #expect(doneGroup.totalCount == 2)
        #expect(doneGroup.leafCount == 2)
        #expect(doneGroup.estimatedMinutesSum == 60)

        // Privacy filter excludes 000005
        let pubSnap = try await store.queryGrid(
            filter: TaskFilter(includePrivate: false),
            groupBy: .customColumn("module"),
            sortBy: .due
        )
        #expect(pubSnap.totalRollup.totalCount == 4)
        #expect(pubSnap.totalRollup.leafCount == 2)
        #expect(pubSnap.totalRollup.estimatedMinutesSum == 105)
        #expect(pubSnap.groups.map(\.groupLabel) == ["search", "store"])

        // Empty filter set matches zero rows
        let emptySnap = try await store.queryGrid(
            filter: TaskFilter(statuses: []),
            groupBy: .status,
            sortBy: .lineOrder
        )
        #expect(emptySnap.tasks.isEmpty)
        #expect(emptySnap.totalRollup.totalCount == 0)
    }

    @Test("FTS5 supports Chinese, English, mixed queries, and escapes special syntax")
    func fts5CJKAndEnglishSearch() async throws {
        let store = try FocalTaskStore(path: ":memory:")
        try await store.upsertDocument(Self.makeSampleDocument(), fileMtime: 1.0, contentHash: "h1")

        let zhHits = try await store.searchFTS(query: "核心架构", limit: 10)
        #expect(zhHits.map(\.anchorID.rawValue) == ["000001"])

        let mixedHits = try await store.searchFTS(query: "分词 FTS5", limit: 10)
        #expect(mixedHits.map(\.anchorID.rawValue) == ["000004"])

        let noteHits = try await store.searchFTS(query: "clear_bindings", limit: 10)
        #expect(noteHits.map(\.anchorID.rawValue) == ["000003"])

        let prefixHits = try await store.searchFTS(query: "Prepar", limit: 10)
        #expect(prefixHits.map(\.anchorID.rawValue) == ["000003"])

        // FTS5 syntax chars must not throw
        let safeHits = try await store.searchFTS(query: "OR \"unclosed (parens)*^", limit: 10)
        #expect(safeHits.isEmpty)

        // Combined FTS inside SmartGrid filter
        let gridSnap = try await store.queryGrid(
            filter: TaskFilter(searchQuery: "存储引擎"),
            groupBy: .none,
            sortBy: .lineOrder
        )
        #expect(gridSnap.tasks.map(\.anchorID.rawValue) == ["000001"])
    }
}
