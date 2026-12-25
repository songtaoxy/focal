import Foundation
import Testing
@testable import FocalCore

@Suite("iOS Path Resolution & iCloud Placeholder Scanning")
struct FocaliOSPathAndBookmarkTests {
    @Test("scanRepository resolves symlinked repo root to canonical relative paths")
    func scanRepositoryResolvesSymlinkedRoot() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("focal-sym-\(UUID().uuidString)", isDirectory: true)
        let realRepo = base.appendingPathComponent("real-repo", isDirectory: true)
        let linkRepo = base.appendingPathComponent("link-repo", isDirectory: true)
        try fm.createDirectory(at: realRepo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try fm.createSymbolicLink(at: linkRepo, withDestinationURL: realRepo)

        let repoFromReal = TaskFileRepository(repoRoot: realRepo)
        let createdInbox = try repoFromReal.createTask(title: "Inbox task", projectPath: "inbox", anchorID: AnchorID(rawValue: "ab12cd"))
        let createdProject = try repoFromReal.createTask(title: "Area task", projectPath: "areas/work/focal", anchorID: AnchorID(rawValue: "ef34gh"))

        let scan = TaskFileRepository(repoRoot: linkRepo).scanRepository()
        let scannedPaths = Set(scan.taskFiles.map(\.filePath))
        #expect(scannedPaths.contains(createdInbox.filePath))
        #expect(scannedPaths.contains(createdProject.filePath))
        #expect(scan.taskFiles.allSatisfy { $0.filePath.contains("/") })
        #expect(scan.projects.contains { $0.projectPath == "areas/work/focal" })
    }

    @Test("scanRepository ignores .icloud placeholders and hidden directories safely")
    func scanRepositoryIgnoresICloudPlaceholders() throws {
        let fm = FileManager.default
        let repo = fm.temporaryDirectory.appendingPathComponent("focal-icloud-\(UUID().uuidString)", isDirectory: true)
        let inbox = repo.appendingPathComponent("inbox", isDirectory: true)
        let hiddenDir = repo.appendingPathComponent("areas/.obsidian", isDirectory: true)
        try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: repo) }

        let placeholder = inbox.appendingPathComponent(".ghost-task--aa11bb.md.icloud")
        try Data("placeholder".utf8).write(to: placeholder)
        let hiddenNote = hiddenDir.appendingPathComponent("ignored--cc22dd.md")
        try Data("---\nid: cc22dd\ntitle: Hidden\nstatus: todo\n---\n".utf8).write(to: hiddenNote)

        let repoObj = TaskFileRepository(repoRoot: repo)
        let realDoc = try repoObj.createTask(title: "Real Task", projectPath: "inbox", anchorID: AnchorID(rawValue: "zz99yy"))

        let scan = repoObj.scanRepository()
        #expect(scan.taskFiles.map(\.filePath) == [realDoc.filePath])
    }

    @Test("relativePath enforces directory boundary to avoid sibling prefix collisions")
    func relativePathEnforcesDirectoryBoundary() {
        let repo = URL(fileURLWithPath: "/tmp/focal-repo", isDirectory: true)
        let siblingFile = URL(fileURLWithPath: "/tmp/focal-repo-2/inbox/task--aa11bb.md")
        let rel = TaskFileRepository(repoRoot: repo).relativePath(of: siblingFile)
        #expect(rel == "task--aa11bb.md")
    }
}
