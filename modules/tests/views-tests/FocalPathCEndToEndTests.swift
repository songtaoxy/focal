import Foundation
import Testing
@testable import FocalCore

@Suite("FocalPathCEndToEndTests")
struct FocalPathCEndToEndTests {
    private func makeTempRoot() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-pathc-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func applyMutation(root: URL, relativePath: String, bytes: Data?) throws {
        let valid = try AtomicFileWriter.validateRelativePath(relativePath)
        let url = root.appendingPathComponent(valid)
        let fm = FileManager.default
        if let bytes {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFileWriter.write(bytes, to: url)
        } else if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    @Test("Path C init, multi-level _project.md, and task/subtask CRUD preserve untouched body bytes")
    func initProjectsAndTaskCRUD() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let initRes = try FocalWorkspaceInitializer.initialize(at: root)
        #expect(initRes.createdDirectories == ["archive", "areas", "inbox", "views"])
        #expect(!initRes.createdInboxFile)

        let metaPaths: [(String, String, String?)] = [
            ("areas/work", "Work", "briefcase"),
            ("areas/work/focal/sync", "Sync Engine", "bolt"),
        ]
        for (projPath, title, icon) in metaPaths {
            let metaURL = root.appendingPathComponent("\(projPath)/_project.md")
            try FileManager.default.createDirectory(at: metaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let node = ProjectNode(projectPath: projPath, title: title, icon: icon, customColumns: ["owner"], hasMetaFile: true)
            try ProjectNodeCodec.serialize(node).write(to: metaURL)
        }

        let repo = TaskFileRepository(repoRoot: root)
        let rawBody = "## Detail\r\nKeep *exact* bytes  \n- [ ] checklist item\n"
        let parent = try repo.createTask(
            title: "Build Path C",
            projectPath: "inbox",
            anchorID: AnchorID(rawValue: "p1a2b3"),
            orderKey: "1000",
            bodyMarkdown: rawBody
        )
        let child = try repo.createTask(
            title: "Wire subtasks",
            projectPath: "inbox",
            anchorID: AnchorID(rawValue: "c4d5e6"),
            parentAnchorID: parent.anchorID,
            orderKey: "2000",
            bodyMarkdown: "Child body"
        )

        let patched = try repo.patchTask(
            relativePath: parent.filePath,
            patch: TaskFilePatch(
                newStatus: .doing,
                newPriority: .p1,
                newTags: ["pathc", "ui"],
                customColumnUpdates: ["owner": "songtao"]
            )
        )
        #expect(patched.status == .doing)
        #expect(patched.meta.priority == .p1)
        #expect(patched.meta.tags == ["pathc", "ui"])
        #expect(patched.meta.customColumns["owner"] == "songtao")
        #expect(patched.bodyMarkdown == rawBody)

        let bodyEdited = try repo.patchTask(
            relativePath: parent.filePath,
            patch: TaskFilePatch(newBodyMarkdown: "## Updated\nNew markdown body\n")
        )
        #expect(bodyEdited.status == .doing)
        #expect(bodyEdited.meta.priority == .p1)
        #expect(bodyEdited.bodyMarkdown == "## Updated\nNew markdown body\n")

        let reparented = try repo.reparentTask(relativePath: child.filePath, newParent: nil, newOrderKey: "3000")
        #expect(reparented.parentAnchorID == nil)
        #expect(reparented.filePath == child.filePath)

        try repo.deleteTask(relativePath: child.filePath)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(child.filePath).path))

        let scan = repo.scanRepository()
        #expect(scan.projects.first { $0.projectPath == "areas/work" }?.title == "Work")
        #expect(scan.projects.first { $0.projectPath == "areas/work/focal" }?.hasMetaFile == false)
        #expect(scan.projects.first { $0.projectPath == "areas/work/focal/sync" }?.hasMetaFile == true)
        #expect(scan.taskFiles.count == 1)
    }

    @Test("Move subtree across directories, archive to archive/YYYY-MM/, and restore")
    func moveArchiveAndRestoreSubtree() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FocalWorkspaceInitializer.initialize(at: root)
        let repo = TaskFileRepository(repoRoot: root)

        let rootTask = try repo.createTask(title: "Root", projectPath: "inbox", anchorID: AnchorID(rawValue: "r11111"))
        let childTask = try repo.createTask(title: "Child", projectPath: "inbox", anchorID: AnchorID(rawValue: "c22222"), parentAnchorID: rootTask.anchorID)
        _ = try repo.createTask(title: "Grandchild", projectPath: "inbox", anchorID: AnchorID(rawValue: "g33333"), parentAnchorID: childTask.anchorID)

        let moves = try repo.moveTaskTree(
            rootAnchorID: rootTask.anchorID,
            toProjectPath: "areas/work/focal",
            allTasks: repo.scanRepository().taskFiles
        )
        #expect(moves.count == 3)
        let afterMove = repo.scanRepository().taskFiles
        #expect(afterMove.allSatisfy { $0.projectPath == "areas/work/focal" })
        #expect(afterMove.first { $0.anchorID == childTask.anchorID }?.parentAnchorID == rootTask.anchorID)

        let archivedPaths = try repo.archiveTaskTree(
            rootAnchorID: rootTask.anchorID,
            monthKey: "2026-12",
            allTasks: afterMove
        )
        #expect(archivedPaths.count == 3)
        #expect(archivedPaths.allSatisfy { $0.hasPrefix("archive/2026-12/") })
        for rel in archivedPaths {
            let doc = try TaskFrontmatterCodec.parse(data: Data(contentsOf: root.appendingPathComponent(rel)), filePath: rel)
            #expect(doc.isArchived)
            #expect(doc.archivedFrom == "areas/work/focal")
        }

        let archivedRoot = try #require(archivedPaths.first { $0.contains("r11111") })
        let restored = try repo.restoreArchivedTask(relativePath: archivedRoot)
        #expect(restored == "areas/work/focal/root--r11111.md")
        let restoredDoc = try TaskFrontmatterCodec.parse(data: Data(contentsOf: root.appendingPathComponent(restored)), filePath: restored)
        #expect(!restoredDoc.isArchived)
        #expect(restoredDoc.archivedFrom == nil)
    }

    @Test("File-level before/after byte snapshots round-trip undo and redo across edits and moves")
    func fileLevelByteUndoRedoRoundTrip() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FocalWorkspaceInitializer.initialize(at: root)
        let repo = TaskFileRepository(repoRoot: root)

        let task = try repo.createTask(
            title: "Undo target",
            projectPath: "inbox",
            anchorID: AnchorID(rawValue: "u9a8b7"),
            bodyMarkdown: "Original body\n"
        )
        let srcURL = root.appendingPathComponent(task.filePath)
        let beforeMoveBytes = try Data(contentsOf: srcURL)

        let moves = try repo.moveTaskTree(
            rootAnchorID: task.anchorID,
            toProjectPath: "areas/work",
            allTasks: repo.scanRepository().taskFiles
        )
        let moved = try #require(moves.first)
        let dstURL = root.appendingPathComponent(moved.to)
        let afterMoveBytes = try Data(contentsOf: dstURL)

        let mutations: [(path: String, before: Data?, after: Data?)] = [
            (moved.from, beforeMoveBytes, nil),
            (moved.to, nil, afterMoveBytes),
        ]

        // Undo in reverse order restores original file and removes destination file.
        for item in mutations.reversed() {
            try applyMutation(root: root, relativePath: item.path, bytes: item.before)
        }
        #expect(try Data(contentsOf: srcURL) == beforeMoveBytes)
        #expect(!FileManager.default.fileExists(atPath: dstURL.path))

        // Redo in forward order replays move byte-identically.
        for item in mutations {
            try applyMutation(root: root, relativePath: item.path, bytes: item.after)
        }
        #expect(!FileManager.default.fileExists(atPath: srcURL.path))
        #expect(try Data(contentsOf: dstURL) == afterMoveBytes)
    }

    @Test("QuickHUD JSON quick_capture envelope reconciles idempotently by anchorID")
    func quickHudJsonSpoolReconcileIdempotent() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FocalWorkspaceInitializer.initialize(at: root)
        let repo = TaskFileRepository(repoRoot: root)
        let reconciler = PathCReconciler(repository: repo)

        let id = try #require(AnchorID(rawValue: "q1w2e3"))
        let payload = """
        {"type":"quick_capture","anchorID":"q1w2e3","text":"Capture from HUD","createdAtISO8601":"2026-12-22T02:00:00Z"}
        """
        let envelope = SyncEnvelope(
            anchorID: id,
            hlcTimestamp: "2026-12-22T02:00:00Z",
            payload: Data(payload.utf8)
        )

        let first = try reconciler.reconcile(spoolEnvelopes: [envelope], walOperations: [], defaultMonthKey: "2026-12")
        #expect(first.createdTaskPaths.count == 1)
        let createdPath = first.createdTaskPaths[0]
        #expect(createdPath.hasPrefix("inbox/"))
        #expect(createdPath.hasSuffix("--q1w2e3.md"))
        let doc = try TaskFrontmatterCodec.parse(data: Data(contentsOf: root.appendingPathComponent(createdPath)), filePath: createdPath)
        #expect(doc.title == "Capture from HUD")
        #expect(doc.created == "2026-12-22T02:00:00Z")

        let second = try reconciler.reconcile(spoolEnvelopes: [envelope], walOperations: [], defaultMonthKey: "2026-12")
        #expect(second.createdTaskPaths.isEmpty)
        #expect(repo.scanRepository().taskFiles.count == 1)
    }
}
