import Foundation
import Testing
@testable import FocalCore

@Suite("Vault P2 Codec, Sniffer & Multi-Mount Scanner")
struct FocalVaultP2CodecScannerTests {
    private func makeTempDir(_ prefix: String = "focal-p2") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("ProjectNodeCodec parses, serializes, and heals focal_project.md losslessly")
    func projectNodeCodecFocalMetaAndHeal() throws {
        let raw = "---\ntitle: Research\nstatus: active\norder: b1\ncustom_note: keep\n---\r\n\r\nBody *verbatim*  \r\n"
        let rawData = Data(raw.utf8)

        let healed = try ProjectNodeCodec.healMissingIDIfNeeded(
            data: rawData,
            projectPath: "areas/research/focal_project.md",
            mountID: "m1"
        )
        #expect(healed.didHeal)
        let pid = try #require(healed.node.projectID)
        #expect(pid.count == AnchorID.length)
        #expect(healed.node.projectPath == "areas/research")
        #expect(healed.node.mountID == "m1")
        #expect(healed.node.bodyMarkdown == "Body *verbatim*  \r\n")
        #expect(healed.node.frontmatter["custom_note"] == "keep")

        // Second heal is a strict no-op
        let second = try ProjectNodeCodec.healMissingIDIfNeeded(data: healed.data, projectPath: "areas/research")
        #expect(!second.didHeal)
        #expect(second.data == healed.data)

        let withParent = ProjectNode(
            projectPath: "areas/research/ml",
            title: "ML",
            projectID: "ml0001",
            parentProjectID: pid,
            mountID: "m1"
        )
        let serialized = ProjectNodeCodec.serialize(withParent)
        let text = String(decoding: serialized, as: UTF8.self)
        #expect(text.contains("id: ml0001"))
        #expect(text.contains("parent_id: \(pid)"))
        let reparsed = try ProjectNodeCodec.parse(data: serialized, projectPath: "areas/research/ml", mountID: "m1")
        #expect(reparsed.projectID == "ml0001")
        #expect(reparsed.parentProjectID == pid)
    }

    @Test("RecordHeaderSniffer sniffs task: Y and clip: Y within 1KB without matching plain notes")
    func headerSnifferAccuracyAndPlainNotes() throws {
        let dir = try makeTempDir("focal-sniff")
        defer { try? FileManager.default.removeItem(at: dir) }

        let taskURL = dir.appendingPathComponent("task.md")
        try Data("---\ntask: Y\nid: a1b2c3\nparent_id: root\n---\n\n# Big body\n".utf8).write(to: taskURL)
        #expect(RecordHeaderSniffer.sniff(url: taskURL) == .matched(kind: .task, id: "a1b2c3", parentID: "root"))

        let clipURL = dir.appendingPathComponent("clip.md")
        let hugeTail = String(repeating: "x", count: 4096)
        try Data("---\nclip: \"Y\" # comment\nid: \"d4e5f6\"\nparent_id: \"\"\n---\n\(hugeTail)".utf8).write(to: clipURL)
        #expect(RecordHeaderSniffer.sniff(url: clipURL) == .matched(kind: .clip, id: "d4e5f6", parentID: nil))

        let plainDivider = dir.appendingPathComponent("divider.md")
        try Data("---\n\nJust prose mentioning task: Y\n".utf8).write(to: plainDivider)
        #expect(RecordHeaderSniffer.sniff(url: plainDivider) == .none)

        let plainFlagN = dir.appendingPathComponent("plain-meta.md")
        try Data("---\ntask: N\nclip: false\ntitle: Regular Note\n---\nHello\n".utf8).write(to: plainFlagN)
        #expect(RecordHeaderSniffer.sniff(url: plainFlagN) == .none)
    }

    @Test("TaskFrontmatterCodec writes task/clip/parent_id, reads legacy parent, heals & promotes losslessly")
    func taskFrontmatterContractHealAndPromote() throws {
        // Legacy parent compatibility
        let legacy = "---\nid: a1b2c3\ntitle: Legacy Child\nparent: z9y8x7\nstatus: todo\n---\n\nKeep me  \n"
        let legacyDoc = try TaskFrontmatterCodec.parse(data: Data(legacy.utf8), filePath: "inbox/child--a1b2c3.md")
        #expect(legacyDoc.parentAnchorID == AnchorID(rawValue: "z9y8x7"))
        #expect(legacyDoc.recordKind == .task)

        let serialized = String(decoding: TaskFrontmatterCodec.serialize(legacyDoc), as: UTF8.self)
        #expect(serialized.contains("task: Y"))
        #expect(serialized.contains("id: a1b2c3"))
        #expect(serialized.contains("parent_id: \"\""))
        #expect(serialized.contains("parent: z9y8x7"))

        // Hand-written task missing id & parent_id
        let handWritten = "---\ntask: Y\ntitle: Quick Note\n---\nExact body line\n"
        let healed = try TaskFrontmatterCodec.healMissingMetadataIfNeeded(
            data: Data(handWritten.utf8),
            filePath: "inbox/quick.md",
            defaultParentID: "p12345"
        )
        #expect(healed.didHeal)
        #expect(healed.document.bodyMarkdown == "Exact body line\n")
        #expect(healed.document.parentProjectID == "p12345")
        let healedText = String(decoding: healed.data, as: UTF8.self)
        #expect(healedText.contains("task: Y"))
        #expect(healedText.contains("id: \(healed.document.anchorID.rawValue)"))
        #expect(healedText.contains("parent_id: p12345"))

        // Promote clip to task preserving clip metadata & body verbatim
        let clipPayload = ClipMarkdownPayload(
            title: "Clip Article",
            sourceUrl: "https://example.com/post",
            sourceTitle: "Example",
            site: "example",
            content: "Paragraph one.\n\nParagraph two.",
            thought: "Convert later",
            tags: "swift, architecture"
        )
        let clipMarkdown = ClipMarkdownBuilder.buildDocument(clipPayload)
        #expect(clipMarkdown.contains("clip: Y"))
        #expect(clipMarkdown.contains("parent_id: \"\""))
        #expect(clipMarkdown.contains("\nid: "))

        let clipData = Data(clipMarkdown.utf8)
        let clipBefore = try TaskFrontmatterCodec.parse(data: clipData, filePath: "clips/article.md")
        #expect(clipBefore.recordKind == .clip)

        let promoted = try TaskFrontmatterCodec.promoteClipToTask(
            data: clipData,
            filePath: "clips/article.md",
            defaultParentID: "root"
        )
        #expect(promoted.didPromote)
        #expect(promoted.document.recordKind == .task)
        #expect(promoted.document.anchorID == clipBefore.anchorID)
        #expect(promoted.document.bodyMarkdown == clipBefore.bodyMarkdown)
        #expect(promoted.document.extraFrontmatter["source_url"] == "https://example.com/post")
        let promotedText = String(decoding: promoted.data, as: UTF8.self)
        #expect(promotedText.contains("task: Y"))
        #expect(!promotedText.contains("clip: Y"))
    }

    @Test("VaultDirectoryScanner handles multi-mount pruning, tree building, cycle breaking, cache & nearest archive")
    func multiMountScannerTreeCacheAndArchive() throws {
        let mountA = try makeTempDir("focal-mount-a")
        let mountB = try makeTempDir("focal-mount-b")
        let nestedMount = mountA.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nestedMount, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: mountA)
            try? FileManager.default.removeItem(at: mountB)
        }

        let fm = FileManager.default
        // Ignored dir should be skipped via skipDescendants
        let ignoredDir = mountA.appendingPathComponent("node_modules/pkg", isDirectory: true)
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try Data("---\ntask: Y\nid: bad001\n---\nIgnored\n".utf8).write(to: ignoredDir.appendingPathComponent("skip.md"))

        // Root project forced to top even with bogus parent_id
        try Data("---\nid: root\nparent_id: cyc001\ntitle: Root\n---\n".utf8)
            .write(to: mountA.appendingPathComponent("focal_project.md"))

        // Physical ancestor fallback
        let workDir = mountA.appendingPathComponent("work/app", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        try Data("---\nid: wrk001\nparent_id: \"\"\ntitle: Work\n---\n".utf8)
            .write(to: mountA.appendingPathComponent("work/focal_project.md"))
        try Data("---\nid: app001\nparent_id: \"\"\ntitle: App\n---\n".utf8)
            .write(to: workDir.appendingPathComponent("focal_project.md"))

        // Cross-mount cycle A <-> B
        let cycADir = mountA.appendingPathComponent("cycA", isDirectory: true)
        let cycBDir = mountB.appendingPathComponent("cycB", isDirectory: true)
        try fm.createDirectory(at: cycADir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cycBDir, withIntermediateDirectories: true)
        try Data("---\nid: cyc001\nparent_id: cyc002\ntitle: CycA\n---\n".utf8)
            .write(to: cycADir.appendingPathComponent("focal_project.md"))
        try Data("---\nid: cyc002\nparent_id: cyc001\ntitle: CycB\n---\n".utf8)
            .write(to: cycBDir.appendingPathComponent("focal_project.md"))

        // Records + plain note
        let taskURL = workDir.appendingPathComponent("t1.md")
        try Data("---\ntask: Y\ntitle: Hand Task\n---\nBody\n".utf8).write(to: taskURL)
        let plainURL = workDir.appendingPathComponent("note.md")
        try Data("# Just a regular note\nNo frontmatter.\n".utf8).write(to: plainURL)

        let vault = VaultDescriptor(
            id: "v-multi",
            name: "Multi",
            mounts: [
                VaultFolderMount(id: "mA", name: "A", path: mountA.path, isPrimary: true),
                VaultFolderMount(id: "mB", name: "B", path: mountB.path),
                VaultFolderMount(id: "mN", name: "Nested", path: nestedMount.path),
            ]
        )
        let scanner = VaultDirectoryScanner(
            filter: CompiledVaultFilter(config: .defaultGlobal),
            healMissingIDs: true
        )

        let first = scanner.scan(vault: vault)
        #expect(first.skippedDirectories.contains("mA::node_modules"))
        #expect(first.tasks.count == 1)
        #expect(first.tasks[0].projectID == "app001")
        #expect(first.tasks[0].mountID == "mA")
        #expect(first.healedPaths.contains("mA::work/app/t1.md"))
        #expect(first.negativeCache.count == 1)

        // Root pinned first with depth 0
        #expect(first.projectTree.first?.node.projectID == "root")
        #expect(first.projectTree.first?.isRootForced == true)
        #expect(first.projectTree.first?.resolvedParentID == nil)

        // Physical ancestor推导: app001 -> wrk001 -> root
        let wrkNode = first.projectTree.first(where: { $0.node.projectID == "wrk001" })
        let appNode = first.projectTree.first(where: { $0.node.projectID == "app001" })
        #expect(wrkNode?.resolvedParentID == "root")
        #expect(appNode?.resolvedParentID == "wrk001")

        // Cycle broken cleanly
        #expect(first.projectTree.contains(where: { $0.cycleBroken }))

        // Second scan reuses negative cache; editing plain note into task promotes detection
        let second = scanner.scan(vault: vault, negativeCache: first.negativeCache)
        #expect(second.negativeCache.count == 1)
        #expect(second.tasks.count == 1)

        let promotedContent = "---\ntask: Y\ntitle: Now a task\n---\nUpdated\n"
        try Data(promotedContent.utf8).write(to: plainURL)
        let futureDate = Date().addingTimeInterval(5)
        try fm.setAttributes([.modificationDate: futureDate], ofItemAtPath: plainURL.path)

        let third = scanner.scan(vault: vault, negativeCache: second.negativeCache)
        #expect(third.tasks.count == 2)
        #expect(third.negativeCache.count == 0)

        // Nearest mount archive resolution (prefers nested mount over mountA)
        let nestedFile = nestedMount.appendingPathComponent("clip-nested.md").path
        let archived = try #require(
            VaultDirectoryScanner.resolveArchivePath(
                forFileAbsolutePath: nestedFile,
                in: vault,
                monthKey: "2026-12"
            )
        )
        #expect(archived.mount.id == "mN")
        #expect(archived.archiveRelativePath == "archive/2026-12/clip-nested.md")
    }
}
