import Foundation
import Testing
@testable import FocalCore

@Suite("Path C Single-Task File & Hierarchy")
struct FocalPathCTests {
    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("focal-pathc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Lossless Frontmatter patch preserves body bytes verbatim")
    func losslessFrontmatterPatch() throws {
        let id = try #require(AnchorID(rawValue: "d4e5f6"))
        let originalBody = "## Notes\r\nKeep *exact* formatting  \n- [ ] inner checklist\n"
        let original = """
        ---
        id: d4e5f6
        title: Rewrite codec
        status: todo
        order: 1000
        tags: [core, codec]
        custom:
          owner: songtao
        custom_extra: preserve-me
        ---

        \(originalBody)
        """
        let data = Data(original.utf8)
        let patchedData = try TaskFrontmatterCodec.applyPatch(
            TaskFilePatch(newStatus: .doing, newPriority: .p1, newActualMinutes: 30),
            to: data,
            filePath: "areas/work/focal/rewrite-codec--d4e5f6.md"
        )
        let parsed = try TaskFrontmatterCodec.parse(data: patchedData, filePath: "areas/work/focal/rewrite-codec--d4e5f6.md")
        #expect(parsed.anchorID == id)
        #expect(parsed.status == .doing)
        #expect(parsed.meta.priority == .p1)
        #expect(parsed.meta.actualMinutes == 30)
        #expect(parsed.meta.tags == ["core", "codec"])
        #expect(parsed.meta.customColumns["owner"] == "songtao")
        #expect(parsed.extraFrontmatter["custom_extra"] == "preserve-me")
        #expect(parsed.bodyMarkdown == originalBody)
    }

    @Test("Project hierarchy with optional _project.md and inferred directories")
    func hierarchicalProjectsAndScan() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = TaskFileRepository(repoRoot: root)

        let metaURL = root.appendingPathComponent("areas/work/focal/_project.md")
        try FileManager.default.createDirectory(at: metaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let proj = ProjectNode(projectPath: "areas/work/focal", title: "Focal Core", customColumns: ["owner"])
        try ProjectNodeCodec.serialize(proj).write(to: metaURL)

        let parent = try repo.createTask(
            title: "Parent Arch",
            projectPath: "areas/work/focal/sync-engine",
            anchorID: AnchorID(rawValue: "a1b2c3"),
            orderKey: "1000",
            meta: InlineMeta(estimatedMinutes: 90)
        )
        let child = try repo.createTask(
            title: "Child WAL",
            projectPath: "areas/work/focal/sync-engine",
            anchorID: AnchorID(rawValue: "d4e5f6"),
            parentAnchorID: parent.anchorID,
            orderKey: "2000",
            status: .done,
            meta: InlineMeta(estimatedMinutes: 45, actualMinutes: 40)
        )

        let scan = repo.scanRepository()
        #expect(scan.projects.count == 3)
        #expect(scan.projects.first(where: { $0.projectPath == "areas/work/focal" })?.title == "Focal Core")
        #expect(scan.projects.first(where: { $0.projectPath == "areas/work/focal/sync-engine" })?.hasMetaFile == false)
        #expect(scan.taskFiles.count == 2)

        let tree = PathCTreeNormalizer.normalize(documents: scan.taskFiles)
        #expect(tree.diagnostics.isEmpty)
        #expect(tree.leafIDs == [child.anchorID])
        let rollup = PathCTreeNormalizer.rollupSubtree(nodes: tree.nodes, leafIDs: tree.leafIDs, projectPathPrefix: "areas/work")
        #expect(rollup.totalCount == 2)
        #expect(rollup.leafCount == 1)
        #expect(rollup.doneLeafCount == 1)
        #expect(rollup.estimatedMinutesSum == 45)
        #expect(rollup.actualMinutesSum == 40)
    }

    @Test("Archive flat monthly bucket and restore via archived_from")
    func archiveAndRestore() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = TaskFileRepository(repoRoot: root)
        let doc = try repo.createTask(title: "Done task", projectPath: "areas/work/focal", anchorID: AnchorID(rawValue: "m2n3p4"), status: .done)
        let archived = try repo.archiveTaskTree(rootAnchorID: doc.anchorID, monthKey: "2026-12", allTasks: [doc])
        #expect(archived == ["archive/2026-12/done-task--m2n3p4.md"])
        let archivedDoc = try TaskFrontmatterCodec.parse(data: Data(contentsOf: root.appendingPathComponent(archived[0])), filePath: archived[0])
        #expect(archivedDoc.isArchived)
        #expect(archivedDoc.archivedFrom == "areas/work/focal")

        let restoredPath = try repo.restoreArchivedTask(relativePath: archived[0])
        #expect(restoredPath == "areas/work/focal/done-task--m2n3p4.md")
        let restoredDoc = try TaskFrontmatterCodec.parse(data: Data(contentsOf: root.appendingPathComponent(restoredPath)), filePath: restoredPath)
        #expect(restoredDoc.archivedFrom == nil)
        #expect(!restoredDoc.isArchived)
    }

    @Test("Cycle breaking and orphan parent recovery")
    func cycleBreakingAndOrphans() throws {
        let a = try #require(AnchorID(rawValue: "a1b2c3"))
        let b = try #require(AnchorID(rawValue: "d4e5f6"))
        let c = try #require(AnchorID(rawValue: "g7h8j9"))
        let missing = try #require(AnchorID(rawValue: "z9y8x7"))
        let docs = [
            TaskFileDocument(anchorID: a, filePath: "inbox/a--a1b2c3.md", projectPath: "inbox", parentAnchorID: b, title: "A"),
            TaskFileDocument(anchorID: b, filePath: "inbox/b--d4e5f6.md", projectPath: "inbox", parentAnchorID: a, title: "B"),
            TaskFileDocument(anchorID: c, filePath: "inbox/c--g7h8j9.md", projectPath: "inbox", parentAnchorID: missing, title: "C"),
        ]
        let normalized = PathCTreeNormalizer.normalize(documents: docs)
        #expect(normalized.nodes.count == 3)
        #expect(normalized.diagnostics.contains(where: { $0.kind == "orphan_parent" && $0.anchorID == c }))
        #expect(normalized.diagnostics.contains(where: { $0.kind == "cycle_broken" }))
    }

    @Test("Reconciler consumes WAL ops for create, patch, reparent, move, and snapshot")
    func reconcilerWorkflow() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = TaskFileRepository(repoRoot: root)
        let reconciler = PathCReconciler(repository: repo)
        let id = try #require(AnchorID(rawValue: "k7x9p2"))
        let ops = [
            WalOperation(opID: "1", anchorID: id, field: .title, value: "Sync test", hlc: HLCTimestamp(physicalMs: 100, logical: 0, nodeID: "m1"), deviceID: "m1"),
            WalOperation(opID: "2", anchorID: id, field: .status, value: "doing", hlc: HLCTimestamp(physicalMs: 101, logical: 0, nodeID: "m1"), deviceID: "m1"),
            WalOperation(opID: "3", anchorID: id, field: .projectPath, value: "areas/work/focal", hlc: HLCTimestamp(physicalMs: 102, logical: 0, nodeID: "m1"), deviceID: "m1"),
        ]
        let report = try reconciler.reconcile(spoolEnvelopes: [], walOperations: ops, defaultMonthKey: "2026-12")
        #expect(report.createdTaskPaths.count == 1)
        #expect(report.movedTaskPaths.count == 1)
        let snapshotData = try reconciler.exportSnapshot(isoTimestamp: "2026-12-22T09:30:00Z")
        let decoded = try JSONDecoder().decode(PathCSyncSnapshot.self, from: snapshotData)
        #expect(decoded.tasks.count == 1)
        #expect(decoded.tasks[0].projectPath == "areas/work/focal")
        #expect(decoded.tasks[0].status == .doing)
    }

    @Test("FocalTaskStore incrementally indexes Path C hierarchy, leaf rollup, and file paths")
    func storeIndexesPathCRepository() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = TaskFileRepository(repoRoot: root)
        let parent = try repo.createTask(
            title: "Parent Story",
            projectPath: "areas/work/focal",
            anchorID: AnchorID(rawValue: "p1q2r3"),
            meta: InlineMeta(estimatedMinutes: 120),
            bodyMarkdown: "Detailed body notes for FTS"
        )
        let child = try repo.createTask(
            title: "Child Subtask",
            projectPath: "areas/work/focal",
            anchorID: AnchorID(rawValue: "c4v5b6"),
            parentAnchorID: parent.anchorID,
            status: .done,
            meta: InlineMeta(estimatedMinutes: 30, actualMinutes: 25)
        )
        let store = try FocalTaskStore(path: ":memory:")
        defer { Task { await store.close() } }
        let firstCount = try await store.syncPathCRepository(repo.scanRepository())
        #expect(firstCount == 2)
        #expect(try await store.fetchTaskFilePath(anchorID: child.anchorID) == child.filePath)
        let (_, total) = try await store.queryRollup(filter: .all, groupBy: .none)
        #expect(total.totalCount == 2)
        #expect(total.leafCount == 1)
        #expect(total.doneLeafCount == 1)
        #expect(total.estimatedMinutesSum == 30)
        #expect(total.actualMinutesSum == 25)
        let secondCount = try await store.syncPathCRepository(repo.scanRepository())
        #expect(secondCount == 0)
        try repo.deleteTask(relativePath: child.filePath)
        let deletedSync = try await store.syncPathCRepository(repo.scanRepository())
        // 1 stale child deletion + 1 parent re-index because parent flips back to isLeaf = 1.
        #expect(deletedSync == 2)
        #expect(try await store.fetchTask(anchorID: child.anchorID) == nil)
        let (_, afterDeleteTotal) = try await store.queryRollup(filter: .all, groupBy: .none)
        #expect(afterDeleteTotal.totalCount == 1)
        #expect(afterDeleteTotal.leafCount == 1)
        #expect(afterDeleteTotal.estimatedMinutesSum == 120)
    }
}
