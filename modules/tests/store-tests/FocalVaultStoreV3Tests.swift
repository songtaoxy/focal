import Foundation
import SQLite3
import Testing
@testable import FocalCore

@Suite("Focal Vault Store V3 Tests")
struct FocalVaultStoreV3Tests {
    private static func makeTempDir(name: String = UUID().uuidString) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-vault-v3-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func write(_ content: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: url)
    }

    private static func querySingleInt(dbPath: String, sql: String) throws -> Int64 {
        let conn = try SQLiteConnection(path: dbPath, readOnly: true)
        defer { conn.close() }
        return try conn.querySingleInt64(sql)
    }

    @Test("Multi-mount sync persists mounts, negative cache, projects, and isolates clips from tasks")
    func multiMountNegativeCacheAndClipIsolation() async throws {
        let dir = try Self.makeTempDir()
        defer { Self.cleanup(dir) }
        let mountA = dir.appendingPathComponent("mount-a", isDirectory: true)
        let mountB = dir.appendingPathComponent("mount-b", isDirectory: true)
        let dbURL = dir.appendingPathComponent("vault.sqlite")

        try Self.write("""
            ---
            id: prj_alpha
            title: Alpha Project
            ---
            """, to: mountA.appendingPathComponent("areas/work/alpha/focal_project.md"))
        try Self.write("""
            ---
            task: Y
            id: 000001
            title: 核心任务 A
            status: todo
            priority: p1
            est: 60
            due: 2026-12-25
            tags: [core]
            ---
            任务正文
            """, to: mountA.appendingPathComponent("areas/work/alpha/task-a.md"))
        try Self.write("""
            ---
            task: Y
            id: 000002
            title: 已完成任务 B
            status: done
            est: 30
            act: 25
            done: 2026-12-25
            ---
            """, to: mountA.appendingPathComponent("areas/work/alpha/task-b.md"))
        let plainNoteURL = mountA.appendingPathComponent("notes/journal.md")
        try Self.write("# 普通日记\n没有任何 focal 前置声明。", to: plainNoteURL)
        try Self.write("""
            ---
            clip: Y
            id: 0000a1
            title: 剪藏文章关于 SQLite
            tags: [reading]
            est: 120
            due: 2026-12-24
            ---
            剪藏全文：WAL 与 mmap 优化。
            """, to: mountB.appendingPathComponent("clips/sqlite-article.md"))
        try Self.write("""
            ---
            clip: Y
            id: 0000a2
            title: 私密剪藏草稿
            private: true
            tags: [secret]
            ---
            私密内容
            """, to: mountB.appendingPathComponent("clips/private-note.md"))

        let vault = VaultDescriptor(
            id: "main-vault",
            name: "Main Vault",
            mounts: [
                VaultFolderMount(id: "m-a", name: "Work", path: mountA.path, isPrimary: true),
                VaultFolderMount(id: "m-b", name: "Clips", path: mountB.path),
            ]
        )
        let scanner = VaultDirectoryScanner(healMissingIDs: false)
        let scan1 = scanner.scan(vault: vault)
        #expect(scan1.tasks.count == 2)
        #expect(scan1.clips.count == 2)
        #expect(scan1.negativeCache.count == 1)

        // Normalizer excludes clips from leafIDs and rollupSubtree.
        let normalized = PathCTreeNormalizer.normalize(documents: scan1.records)
        #expect(normalized.leafIDs.count == 2)
        #expect(!normalized.leafIDs.contains(AnchorID(rawValue: "0000a1")!))
        let subtreeRollup = PathCTreeNormalizer.rollupSubtree(
            nodes: normalized.nodes,
            leafIDs: normalized.leafIDs,
            projectPathPrefix: "",
            recordMetaByID: normalized.recordMetaByID
        )
        #expect(subtreeRollup.totalCount == 2)
        #expect(subtreeRollup.leafCount == 2)
        #expect(subtreeRollup.estimatedMinutesSum == 90)

        let store = try FocalTaskStore(databaseURL: dbURL)
        #expect(try await store.schemaVersion() == SchemaMigrations.currentVersion)
        let changed1 = try await store.syncVaultScan(vault: vault, scan: scan1)
        #expect(changed1 == 4)
        #expect(try Self.querySingleInt(dbPath: dbURL.path, sql: "SELECT COUNT(*) FROM vault_mounts;") == 2)
        #expect(try Self.querySingleInt(dbPath: dbURL.path, sql: "SELECT COUNT(*) FROM ignored_files_cache;") == 1)

        // Grid, Rollup, Analytics, and project counts default strictly to record_kind = 'task'.
        let grid = try await store.queryGrid()
        #expect(grid.tasks.count == 2)
        #expect(grid.totalRollup.leafCount == 2)
        #expect(grid.totalRollup.doneLeafCount == 1)
        #expect(grid.totalRollup.estimatedMinutesSum == 90)
        #expect(grid.totalRollup.actualMinutesSum == 25)

        let analytics = try await store.queryAnalytics(includePrivate: true, referenceDate: "2026-12-25")
        #expect(analytics.totalCount == 2)
        #expect(analytics.overdueCount == 0)
        #expect(analytics.doneTodayCount == 1)

        let (projects, taskCounts) = try await store.fetchProjectsWithCounts()
        let alphaProj = projects.first { $0.projectID == "prj_alpha" }
        #expect(alphaProj?.mountID == "m-a")
        #expect(taskCounts["areas/work/alpha"] == 2)

        // Fast clip queries with filters.
        let allClips = try await store.fetchClipRecords()
        #expect(allClips.count == 2)
        #expect(allClips.allSatisfy { $0.recordKind == .clip })
        let publicClips = try await store.fetchClipRecords(mountID: "m-b", includePrivate: false)
        #expect(publicClips.count == 1)
        #expect(publicClips.first?.anchorID.rawValue == "0000a1")
        let searchedClips = try await store.fetchClipRecords(searchQuery: "SQLite")
        #expect(searchedClips.count == 1)
        #expect(searchedClips.first?.bodyMarkdown.contains("WAL") == true)
        await store.close()

        // Wake-up: fresh store restores negative cache and skips unchanged plain note.
        let reopened = try FocalTaskStore(databaseURL: dbURL)
        let restoredCache = try await reopened.loadNegativeCache(mountID: "m-a")
        #expect(restoredCache.count == 1)
        let stdPlain = plainNoteURL.resolvingSymlinksInPath().standardizedFileURL.path
        let attrs = try FileManager.default.attributesOfItem(atPath: stdPlain)
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        #expect(restoredCache.shouldSkip(absolutePath: stdPlain, mtime: mtime, size: size))
        let scan2 = scanner.scan(vault: vault, negativeCache: restoredCache)
        #expect(scan2.negativeCache.count == 1)
        let changed2 = try await reopened.syncVaultScan(vault: vault, scan: scan2)
        #expect(changed2 == 0)

        // Modifying plain note into a task invalidates cache via mtime/size change.
        try Self.write("---\ntask: Y\nid: 000003\ntitle: 升级日记任务\nstatus: todo\n---\n", to: plainNoteURL)
        let scan3 = scanner.scan(vault: vault, negativeCache: restoredCache)
        #expect(scan3.tasks.count == 3)
        #expect(scan3.negativeCache.count == 0)
        await reopened.close()
    }

    @Test("promoteClipToTask moves record from clip query into task grid and rollups")
    func promoteClipToTaskSync() async throws {
        let dir = try Self.makeTempDir()
        defer { Self.cleanup(dir) }
        let dbURL = dir.appendingPathComponent("promote.sqlite")
        let clipPath = "clips/design-spec.md"
        let clipRaw = """
            ---
            clip: Y
            id: 0000b9
            title: 设计规范剪藏
            est: 45
            tags: [design]
            ---
            保留正文内容。
            """
        let clipDoc = try TaskFrontmatterCodec.parse(data: Data(clipRaw.utf8), filePath: clipPath)
        let clipAsClip = TaskFileDocument(
            anchorID: clipDoc.anchorID,
            filePath: clipDoc.filePath,
            projectPath: clipDoc.projectPath,
            title: clipDoc.title,
            meta: clipDoc.meta,
            bodyMarkdown: clipDoc.bodyMarkdown,
            mountID: "m-clips",
            recordKind: .clip
        )
        let scan = PathCRepositoryScan(
            projects: [],
            taskFiles: [clipAsClip],
            mtimesByPath: [clipPath: 100],
            hashesByPath: [clipPath: "h1"]
        )
        let store = try FocalTaskStore(databaseURL: dbURL)
        try await store.syncPathCRepository(scan)

        #expect(try await store.fetchClipRecords().count == 1)
        #expect(try await store.queryGrid().tasks.isEmpty)

        let promoted = try TaskFrontmatterCodec.promoteClipToTask(data: Data(clipRaw.utf8), filePath: clipPath)
        #expect(promoted.didPromote)
        let promotedWithMount = TaskFileDocument(
            anchorID: promoted.document.anchorID,
            filePath: promoted.document.filePath,
            projectPath: promoted.document.projectPath,
            title: promoted.document.title,
            meta: promoted.document.meta,
            bodyMarkdown: promoted.document.bodyMarkdown,
            mountID: "m-clips",
            recordKind: .task
        )
        try await store.promoteClipToTask(promotedWithMount, fileMtime: 200, contentHash: "h2")

        #expect(try await store.fetchClipRecords().isEmpty)
        let grid = try await store.queryGrid()
        #expect(grid.tasks.count == 1)
        #expect(grid.tasks.first?.anchorID.rawValue == "0000b9")
        #expect(grid.totalRollup.leafCount == 1)
        #expect(grid.totalRollup.estimatedMinutesSum == 45)
        let (_, counts) = try await store.fetchProjectsWithCounts()
        #expect(counts["clips"] == 1)
        await store.close()
    }
}
