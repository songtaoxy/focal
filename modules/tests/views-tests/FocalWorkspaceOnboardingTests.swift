import Foundation
import Testing
@testable import FocalCore

@Suite("FocalWorkspaceOnboardingTests")
struct FocalWorkspaceOnboardingTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-onboarding-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Classify missing views directory separately from corrupt and duplicate specs")
    func classifyIssueKinds() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let loader = ViewSpecLoader()
        let missing = loader.loadDirectory(at: dir.appendingPathComponent("views", isDirectory: true))
        #expect(missing.usedFallback)
        #expect(missing.isMissingViewsDirectoryOnly)
        #expect(!missing.hasCorruptOrDuplicateIssues)
        #expect(missing.issues.count == 1)
        #expect(missing.issues[0].kind == .missingViewsDirectory)
        #expect(missing.issues.corruptOrDuplicateCount == 0)

        let viewsAsFile = dir.appendingPathComponent("views-file")
        try Data("not a dir".utf8).write(to: viewsAsFile)
        let notDir = loader.loadDirectory(at: viewsAsFile)
        #expect(notDir.usedFallback)
        #expect(!notDir.isMissingViewsDirectoryOnly)
        #expect(notDir.hasCorruptOrDuplicateIssues)
        #expect(notDir.issues.first?.kind == .unreadableDirectory)

        let mixedDir = dir.appendingPathComponent("mixed-views", isDirectory: true)
        try FileManager.default.createDirectory(at: mixedDir, withIntermediateDirectories: true)
        let validData = try ViewSpec.defaultTodayFocus.encode()
        try validData.write(to: mixedDir.appendingPathComponent("a-valid.json"))
        try validData.write(to: mixedDir.appendingPathComponent("b-dup.json"))
        try Data("{broken".utf8).write(to: mixedDir.appendingPathComponent("c-corrupt.json"))

        let mixed = loader.loadDirectory(at: mixedDir)
        #expect(!mixed.usedFallback)
        #expect(!mixed.isMissingViewsDirectoryOnly)
        #expect(mixed.hasCorruptOrDuplicateIssues)
        #expect(mixed.issues.count == 2)
        #expect(mixed.issues.corruptOrDuplicateCount == 2)
        #expect(mixed.issues.contains { $0.kind == .duplicateViewID && $0.fileName == "b-dup.json" })
        #expect(mixed.issues.contains { $0.kind == .invalidSpec && $0.fileName == "c-corrupt.json" })
    }

    @Test("Issue collection helpers classify mixed missing and corrupt records")
    func issueCollectionHelpers() {
        let missing = ViewSpecLoadIssue(fileName: "views", filePath: "/tmp/views", reason: "missing", kind: .missingViewsDirectory)
        let corrupt = ViewSpecLoadIssue(fileName: "bad.json", filePath: "/tmp/views/bad.json", reason: "bad", kind: .invalidSpec)

        #expect([missing].isMissingViewsDirectoryOnly)
        #expect(![missing].hasCorruptOrDuplicateIssues)
        #expect([missing].corruptOrDuplicateCount == 0)

        #expect(![missing, corrupt].isMissingViewsDirectoryOnly)
        #expect([missing, corrupt].hasCorruptOrDuplicateIssues)
        #expect([missing, corrupt].corruptOrDuplicateCount == 1)

        #expect(![ViewSpecLoadIssue]().isMissingViewsDirectoryOnly)
        #expect(![ViewSpecLoadIssue]().hasCorruptOrDuplicateIssues)
    }

    @Test("Initialize empty workspace creates Path C directories and presets without inbox.md")
    func initializeEmptyWorkspaceAndRecover() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let viewsURL = dir.appendingPathComponent("views", isDirectory: true)
        let before = ViewSpecLoader().loadDirectory(at: viewsURL)
        #expect(before.isMissingViewsDirectoryOnly)

        let initResult = try FocalWorkspaceInitializer.initialize(at: dir)
        #expect(initResult.createdAnyFile)
        #expect(!initResult.createdInboxFile)
        #expect(!initResult.hasLegacyInboxFile)
        #expect(initResult.createdDirectories == ["archive", "areas", "inbox", "views"])
        #expect(initResult.skippedViewPresetFiles.isEmpty)
        #expect(initResult.createdViewPresetFiles.count == ViewSpec.builtInDefaults.count)

        let fm = FileManager.default
        for name in FocalWorkspaceInitializer.pathCDirectories {
            var isDir: ObjCBool = false
            let path = dir.appendingPathComponent(name, isDirectory: true).path
            #expect(fm.fileExists(atPath: path, isDirectory: &isDir))
            #expect(isDir.boolValue)
        }
        #expect(!fm.fileExists(atPath: dir.appendingPathComponent("inbox.md").path))

        let after = ViewSpecLoader().loadDirectory(at: viewsURL)
        #expect(!after.usedFallback)
        #expect(after.issues.isEmpty)
        #expect(after.specs.map(\.id) == ViewSpec.builtInDefaults.map(\.id).sorted())
    }

    @Test("Initialize workspace is idempotent and keeps legacy inbox.md read-only")
    func initializeIsIdempotentWithoutOverwriting() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let viewsURL = dir.appendingPathComponent("views", isDirectory: true)
        try FileManager.default.createDirectory(at: viewsURL, withIntermediateDirectories: true)

        let customToday = ViewSpec(
            id: ViewSpec.defaultTodayFocus.id,
            title: "My Custom Today",
            filter: ViewFilterSpec(statuses: [.doing], includePrivate: false),
            groupBy: .none,
            sortBy: .priority,
            columns: ["status", "title"],
            showLeafRollup: false
        )
        let customTodayURL = viewsURL.appendingPathComponent("today-focus.json")
        let customTodayData = try customToday.encode()
        try customTodayData.write(to: customTodayURL)

        let corruptURL = viewsURL.appendingPathComponent("broken.json")
        let corruptData = Data("{not-valid".utf8)
        try corruptData.write(to: corruptURL)

        let inboxURL = dir.appendingPathComponent("inbox.md")
        let customInboxData = Data("---\ntitle: Keep\n---\n- [ ] Existing !p1 ^ab12cd\n".utf8)
        try customInboxData.write(to: inboxURL)

        let first = try FocalWorkspaceInitializer.initialize(at: dir)
        #expect(!first.createdInboxFile)
        #expect(first.hasLegacyInboxFile)
        #expect(first.createdDirectories == ["archive", "areas", "inbox"])
        #expect(first.skippedViewPresetFiles == ["today-focus.json"])
        #expect(first.createdViewPresetFiles.count == ViewSpec.builtInDefaults.count - 1)

        #expect(try Data(contentsOf: customTodayURL) == customTodayData)
        #expect(try Data(contentsOf: corruptURL) == corruptData)
        #expect(try Data(contentsOf: inboxURL) == customInboxData)

        let second = try FocalWorkspaceInitializer.initialize(at: dir)
        #expect(!second.createdAnyFile)
        #expect(!second.createdInboxFile)
        #expect(second.hasLegacyInboxFile)
        #expect(second.createdDirectories.isEmpty)
        #expect(second.createdViewPresetFiles.isEmpty)
        #expect(second.skippedViewPresetFiles.count == ViewSpec.builtInDefaults.count)

        let reloaded = ViewSpecLoader().loadDirectory(at: viewsURL)
        #expect(reloaded.specs.first(where: { $0.id == "today-focus" })?.title == "My Custom Today")
        #expect(reloaded.issues.count == 1)
        #expect(reloaded.issues.first?.kind == .invalidSpec)
        #expect(reloaded.issues.first?.fileName == "broken.json")
    }

    @Test("Migrate legacy inbox.md non-destructively and idempotently into inbox/")
    func migrateLegacyInboxToPathC() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacyURL = dir.appendingPathComponent("inbox.md")
        let legacyData = Data("---\ntitle: Legacy\n---\n- [ ] Legacy alpha !p1 ^ab12cd\n  > Keep note line\n- [x] Legacy beta ^ef34gh\n".utf8)
        try legacyData.write(to: legacyURL)

        let migrated = try FocalWorkspaceInitializer.migrateLegacyInbox(at: dir)
        #expect(migrated == 2)
        #expect(try Data(contentsOf: legacyURL) == legacyData)

        let scan = TaskFileRepository(repoRoot: dir).scanRepository()
        #expect(scan.taskFiles.count == 2)
        let alpha = scan.taskFiles.first { $0.anchorID.rawValue == "ab12cd" }
        #expect(alpha?.projectPath == "inbox")
        #expect(alpha?.meta.priority == .p1)
        #expect(alpha?.bodyMarkdown.contains("Keep note line") == true)
        #expect(scan.taskFiles.first { $0.anchorID.rawValue == "ef34gh" }?.status == .done)

        let rerun = try FocalWorkspaceInitializer.migrateLegacyInbox(at: dir)
        #expect(rerun == 0)
        #expect(TaskFileRepository(repoRoot: dir).scanRepository().taskFiles.count == 2)
    }

    @Test("Initialize workspace rejects file collisions on Path C directories")
    func initializeRejectsPathCollisions() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("file".utf8).write(to: dir.appendingPathComponent("views"))
        #expect(throws: WorkspaceInitializationError.viewsPathNotDirectory(dir.appendingPathComponent("views", isDirectory: true).path)) {
            try FocalWorkspaceInitializer.initialize(at: dir)
        }

        let dir2 = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir2) }
        try Data("file".utf8).write(to: dir2.appendingPathComponent("inbox"))
        #expect(throws: WorkspaceInitializationError.directoryPathIsFile(dir2.appendingPathComponent("inbox", isDirectory: true).path)) {
            try FocalWorkspaceInitializer.initialize(at: dir2)
        }
    }
}
