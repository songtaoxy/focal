import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Local Git Bridge, Semantic Diff & Single-Task Revert")
struct FocalGitBridgeTests {
    private func makeTempRepo() throws -> (URL, FocalGitBridge) {
        let repoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-git-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
        let bridge = FocalGitBridge(repoURL: repoURL)
        return (repoURL, bridge)
    }

    private func initRepo(_ bridge: FocalGitBridge) async throws {
        try await bridge.runner.run(["init", "-b", "main"])
        try await bridge.runner.run(["config", "user.email", "test@focal.local"])
        try await bridge.runner.run(["config", "user.name", "Focal Test"])
    }

    private func commitAll(_ bridge: FocalGitBridge, message: String) async throws -> String {
        try await bridge.runner.run(["add", "-A"])
        try await bridge.runner.run(["commit", "-m", message])
        let res = try await bridge.runner.run(["rev-parse", "HEAD"])
        return res.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test("Snapshot refs support create, list, rollback, and reject shell injection")
    func snapshotRefLifecycleAndSafety() async throws {
        let (repoURL, bridge) = try makeTempRepo()
        defer { try? FileManager.default.removeItem(at: repoURL) }
        try await initRepo(bridge)

        let projectFile = repoURL.appendingPathComponent("areas/work/demo.md")
        try FileManager.default.createDirectory(
            at: projectFile.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let v1 = "---\ntitle: Demo\n---\n\n## Core\n- [ ] Task one !p1 ^0a1b2c\n"
        try Data(v1.utf8).write(to: projectFile)
        let c1 = try await commitAll(bridge, message: "init")

        let snap1 = try await bridge.createSnapshotRef(label: "before-batch-1")
        #expect(snap1.name == "refs/focal-snapshots/before-batch-1")
        #expect(snap1.commitHash == c1)

        let v2 = "---\ntitle: Demo\n---\n\n## Core\n- [x] Task one !p0 ^0a1b2c\n"
        try Data(v2.utf8).write(to: projectFile)
        _ = try await commitAll(bridge, message: "update")

        let listed = try await bridge.listSnapshotRefs()
        #expect(listed == [snap1])

        // Rollback restores v1 verbatim
        try await bridge.snapshots.rollback(toRef: snap1.name)
        let restored = try String(contentsOf: projectFile, encoding: .utf8)
        #expect(restored == v1)

        // Injection and traversal guards
        await #expect(throws: GitError.invalidRefName("bad;rm -rf /")) {
            try await bridge.createSnapshotRef(label: "bad;rm -rf /")
        }
        await #expect(throws: GitError.invalidRefName("--exec=id")) {
            try await bridge.createSnapshotRef(label: "--exec=id")
        }
        await #expect(throws: GitError.invalidCommitish("HEAD;id")) {
            try await bridge.semanticDiff(fromCommit: "HEAD;id", toCommit: "HEAD")
        }
        let anchor = try #require(AnchorID(rawValue: "0a1b2c"))
        await #expect(throws: GitError.invalidRelativePath("../etc/passwd")) {
            try await bridge.revertTask(anchorID: anchor, inFile: "../etc/passwd", toCommit: c1)
        }
    }

    @Test("AST semantic diff reports added/modified/removed tasks and reverts single task losslessly")
    func semanticDiffAndSingleTaskRevert() async throws {
        let (repoURL, bridge) = try makeTempRepo()
        defer { try? FileManager.default.removeItem(at: repoURL) }
        try await initRepo(bridge)

        let relPath = "areas/work/engine.md"
        let fileURL = repoURL.appendingPathComponent(relPath)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let v1 = [
            "---",
            "title: Engine",
            "---",
            "",
            "## Sprint",
            "- [ ] Keep untouched alpha !p2 ^0a1b2c",
            "- [ ] Modify status beta !p1 ^1c2d3f",
            "- [ ] Remove me gamma ^2e3f4g",
            "",
        ].joined(separator: "\n")
        try Data(v1.utf8).write(to: fileURL)
        let c1 = try await commitAll(bridge, message: "v1")

        let v2 = [
            "---",
            "title: Engine",
            "---",
            "",
            "## Sprint",
            "- [x] Keep untouched alpha !p2 ^0a1b2c",
            "- [-] Modify status beta !p0 due:2026-12-30 ^1c2d3f",
            "- [ ] Newly added delta !p1 ^3h4j5k",
            "",
        ].joined(separator: "\n")
        try Data(v2.utf8).write(to: fileURL)
        let c2 = try await commitAll(bridge, message: "v2")

        let changes = try await bridge.semanticDiff(fromCommit: c1, toCommit: c2)
        #expect(changes.count == 4)

        let byAnchor = Dictionary(uniqueKeysWithValues: changes.map { ($0.anchorID.rawValue, $0) })
        #expect(byAnchor["0a1b2c"]?.kind == .modified)
        #expect(byAnchor["0a1b2c"]?.changedFields == [.status])
        #expect(byAnchor["1c2d3f"]?.kind == .modified)
        #expect(byAnchor["1c2d3f"]?.changedFields == [.status, .priority, .due])
        #expect(byAnchor["2e3f4g"]?.kind == .removed)
        #expect(byAnchor["3h4j5k"]?.kind == .added)

        // Revert ONLY `^1c2d3f` back to c1; all other lines in v2 must remain untouched
        let betaAnchor = try #require(AnchorID(rawValue: "1c2d3f"))
        try await bridge.revertTask(anchorID: betaAnchor, inFile: relPath, toCommit: c1)
        let afterRevert = try String(contentsOf: fileURL, encoding: .utf8)

        let expected = [
            "---",
            "title: Engine",
            "---",
            "",
            "## Sprint",
            "- [x] Keep untouched alpha !p2 ^0a1b2c",
            "- [ ] Modify status beta !p1 ^1c2d3f",
            "- [ ] Newly added delta !p1 ^3h4j5k",
            "",
        ].joined(separator: "\n")
        #expect(afterRevert == expected)
    }

    @Test("SingleTaskReverter preserves CRLF line endings when reverting a single line")
    func singleTaskRevertPreservesCRLF() async throws {
        let (repoURL, bridge) = try makeTempRepo()
        defer { try? FileManager.default.removeItem(at: repoURL) }
        try await initRepo(bridge)

        let relPath = "areas/personal/crlf.md"
        let fileURL = repoURL.appendingPathComponent(relPath)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let v1 = "---\r\ntitle: CRLF\r\n---\r\n\r\n## List\r\n- [ ] First task ^0a1b2c\r\n- [ ] Second task ^1c2d3f\r\n"
        try Data(v1.utf8).write(to: fileURL)
        let c1 = try await commitAll(bridge, message: "v1-crlf")

        let v2 = "---\r\ntitle: CRLF\r\n---\r\n\r\n## List\r\n- [x] First task ^0a1b2c\r\n- [x] Second task ^1c2d3f\r\n"
        try Data(v2.utf8).write(to: fileURL)
        _ = try await commitAll(bridge, message: "v2-crlf")

        let first = try #require(AnchorID(rawValue: "0a1b2c"))
        try await bridge.revertTask(anchorID: first, inFile: relPath, toCommit: c1)
        let actual = try Data(contentsOf: fileURL)
        let expected = Data("---\r\ntitle: CRLF\r\n---\r\n\r\n## List\r\n- [ ] First task ^0a1b2c\r\n- [x] Second task ^1c2d3f\r\n".utf8)
        #expect(actual == expected)
    }
}
