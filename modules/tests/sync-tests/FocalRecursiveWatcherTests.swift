import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Recursive Watcher Tests")
struct FocalRecursiveWatcherTests {
    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-rec-watcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private final class BatchCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var batches: [[String]] = []
        func append(_ batch: [String]) { lock.withLock { batches.append(batch) } }
        func allPaths() -> [String] { lock.withLock { batches.flatMap { $0 } } }
        func snapshot() -> [[String]] { lock.withLock { batches } }
    }

    @Test("RecursiveDirectorySnapshot returns nested relative paths and ignores metadata dirs")
    func recursiveSnapshotIgnoresMetadataDirs() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectDir = root.appendingPathComponent("areas/work", isDirectory: true)
        let gitDir = root.appendingPathComponent(".git/objects", isDirectory: true)
        let worktreesDir = root.appendingPathComponent(".worktrees/feat", isDirectory: true)
        let focalDir = root.appendingPathComponent(".focal/cache", isDirectory: true)
        let walDir = root.appendingPathComponent("_ops_wal/segments", isDirectory: true)
        for dir in [projectDir, gitDir, worktreesDir, focalDir, walDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try Data("- [ ] task".utf8).write(to: projectDir.appendingPathComponent("roadmap.md"))
        try Data("git".utf8).write(to: gitDir.appendingPathComponent("ab.pack"))
        try Data("wt".utf8).write(to: worktreesDir.appendingPathComponent("ignored.md"))
        try Data("meta".utf8).write(to: focalDir.appendingPathComponent("state.json"))
        try Data("wal".utf8).write(to: walDir.appendingPathComponent("001.wal"))
        try Data("tmp".utf8).write(to: projectDir.appendingPathComponent(".tmp-write.md"))

        let snapshot = RecursiveDirectorySnapshot.capture(directoryURL: root)
        #expect(Array(snapshot.entries.keys) == ["areas/work/roadmap.md"])
        #expect(snapshot.directories.contains(""))
        #expect(snapshot.directories.contains("areas"))
        #expect(snapshot.directories.contains("areas/work"))
        #expect(!snapshot.directories.contains(".git"))
        #expect(!snapshot.directories.contains("_ops_wal"))
    }

    @Test("DebouncedFSWatcher captures nested add, modify, and delete under areas/<area>/<project>.md")
    func nestedAddModifyDeleteCaptured() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let areaDir = root.appendingPathComponent("areas/work", isDirectory: true)
        try FileManager.default.createDirectory(at: areaDir, withIntermediateDirectories: true)

        let collector = BatchCollector()
        let watcher = DebouncedFSWatcher(directoryURL: root, debounceNanoseconds: 50_000_000)
        try await watcher.start { changed in
            collector.append(changed)
        }

        let initialWatched = await watcher.watchedDirectoryPaths()
        #expect(initialWatched.contains(""))
        #expect(initialWatched.contains("areas"))
        #expect(initialWatched.contains("areas/work"))

        let fileURL = areaDir.appendingPathComponent("alpha.md")
        try Data("- [ ] v1".utf8).write(to: fileURL, options: .atomic)
        try await Task.sleep(nanoseconds: 180_000_000)
        #expect(collector.allPaths().contains("areas/work/alpha.md"))

        // Modify with larger payload and confirm diff emission.
        try Data("- [ ] v2 modified content longer".utf8).write(to: fileURL, options: .atomic)
        let modDiff = await watcher.flushDiff()
        #expect(modDiff == ["areas/work/alpha.md"])

        // Create ignored metadata file and verify it never leaks into diffs.
        let gitDir = root.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try Data("commit".utf8).write(to: gitDir.appendingPathComponent("HEAD"), options: .atomic)
        let ignoredDiff = await watcher.flushDiff()
        #expect(ignoredDiff.isEmpty)

        // Delete nested file and verify deletion is emitted.
        try FileManager.default.removeItem(at: fileURL)
        try await Task.sleep(nanoseconds: 180_000_000)
        let batches = collector.snapshot()
        #expect(batches.last == ["areas/work/alpha.md"])

        await watcher.stop()
        #expect(await watcher.watchedDirectoryPaths().isEmpty)
    }

    @Test("DebouncedFSWatcher dynamically attaches new subdirectory sources and releases on stop")
    func dynamicSubdirectoryAttachment() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let collector = BatchCollector()
        let watcher = DebouncedFSWatcher(directoryURL: root, debounceNanoseconds: 50_000_000)
        try await watcher.start { changed in
            collector.append(changed)
        }

        let newArea = root.appendingPathComponent("areas/life", isDirectory: true)
        try FileManager.default.createDirectory(at: newArea, withIntermediateDirectories: true)
        try Data("- [ ] read book".utf8).write(
            to: newArea.appendingPathComponent("habits.md"),
            options: .atomic
        )
        try await Task.sleep(nanoseconds: 220_000_000)

        let watchedAfterAdd = await watcher.watchedDirectoryPaths()
        #expect(watchedAfterAdd.contains("areas"))
        #expect(watchedAfterAdd.contains("areas/life"))
        #expect(collector.allPaths().contains("areas/life/habits.md"))

        // Remove newly created subdirectory and verify watcher cleans up its source.
        try FileManager.default.removeItem(at: newArea)
        _ = await watcher.flushDiff()
        let watchedAfterRemove = await watcher.watchedDirectoryPaths()
        #expect(!watchedAfterRemove.contains("areas/life"))

        await watcher.stop()
        #expect(await watcher.watchedDirectoryPaths().isEmpty)
    }

    @Test("DebouncedFSWatcher coalesces rapid nested edits into one sorted batch")
    func coalescesNestedEdits() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("areas/a", isDirectory: true)
        let dirB = root.appendingPathComponent("areas/b", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let collector = BatchCollector()
        let watcher = DebouncedFSWatcher(directoryURL: root, debounceNanoseconds: 60_000_000)
        try await watcher.start { changed in
            collector.append(changed)
        }

        try Data("b".utf8).write(to: dirB.appendingPathComponent("two.md"))
        await watcher.notifyChangeBurst()
        try Data("a".utf8).write(to: dirA.appendingPathComponent("one.md"))
        await watcher.notifyChangeBurst()

        for _ in 0..<75 {
            if !collector.snapshot().isEmpty { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        let batches = collector.snapshot()
        #expect(batches.count == 1)
        #expect(batches.first == ["areas/a/one.md", "areas/b/two.md"])

        await watcher.stop()
    }
}
