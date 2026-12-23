import Foundation
import Testing
@testable import FocalCore

@Suite("FocalClipVaultBrowseTests")
struct FocalClipVaultBrowseTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-clip-browse-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Round-trips 11-field Frontmatter and Markdown body sections via ClipMarkdownParser")
    func roundTripsStructuredClip() {
        let tokyoTZ = TimeZone(secondsFromGMT: 9 * 3600) ?? .gmt
        let fixedDate = Date(timeIntervalSince1970: 1_766_510_700)
        let payload = ClipMarkdownPayload(
            title: "跨端摘录 \"引号\" 测试",
            createdAt: fixedDate,
            sourceUrl: "https://example.com/post",
            sourceTitle: "示例文章",
            site: "safari",
            selectionType: .word,
            content: "核心句：纯文本 Markdown 是唯一事实源。",
            context: "围绕跨设备同步的上下文段落。",
            includeContext: true,
            thought: "在 FocalMac 里直接分拣转待办。",
            tags: "架构, iCloud, 摘录",
            quoteExcerpt: true,
            sourceType: "ios",
            sourceApp: "Safari",
            sourceBundleId: "com.apple.mobilesafari"
        )
        let doc = ClipMarkdownBuilder.buildDocument(payload, timeZone: tokyoTZ)
        let parsed = ClipMarkdownParser.parse(
            markdown: doc,
            relativePath: "2026/12/sample.md",
            fullPath: "/tmp/vault/2026/12/sample.md"
        )

        #expect(parsed.isStructuredClip)
        #expect(!parsed.isArchived)
        #expect(parsed.title == "跨端摘录 \"引号\" 测试")
        #expect(parsed.sourceUrl == "https://example.com/post")
        #expect(parsed.sourceTitle == "示例文章")
        #expect(parsed.site == "safari")
        #expect(parsed.selectionType == .word)
        #expect(parsed.hasThought)
        #expect(parsed.tags == ["架构", "iCloud", "摘录"])
        #expect(parsed.sourceType == "ios")
        #expect(parsed.sourceApp == "Safari")
        #expect(parsed.sourceBundleId == "com.apple.mobilesafari")
        #expect(parsed.excerptMarkdown == "核心句：纯文本 Markdown 是唯一事实源。")
        #expect(parsed.contextMarkdown == "围绕跨设备同步的上下文段落。")
        #expect(parsed.thoughtMarkdown == "在 FocalMac 里直接分拣转待办。")
        #expect(parsed.createdAt != nil)
    }

    @Test("Falls back cleanly for plain Markdown files without Frontmatter")
    func parsesPlainMarkdownFallback() {
        let plain = """
        # 手写笔记标题

        这是没有 Frontmatter 的普通 Markdown 内容。
        """
        let parsed = ClipMarkdownParser.parse(
            markdown: plain,
            relativePath: "notes/plain.md",
            fullPath: "/tmp/vault/notes/plain.md"
        )
        #expect(!parsed.isStructuredClip)
        #expect(parsed.title == "手写笔记标题")
        #expect(parsed.excerptMarkdown.contains("没有 Frontmatter"))
        #expect(parsed.tags.isEmpty)
        #expect(!parsed.hasThought)
    }

    @Test("Scans recursively, ignores hidden files, archives to archive/YYYY-MM, and restores safely")
    func scansArchivesAndRestores() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let hidden = root.appendingPathComponent(".hidden.md")
        try "ignored".write(to: hidden, atomically: true, encoding: .utf8)

        let olderDoc = ClipMarkdownBuilder.buildDocument(
            ClipMarkdownPayload(
                title: "旧摘录",
                createdAt: Date(timeIntervalSince1970: 1_760_000_000),
                content: "较早内容"
            )
        )
        let newerDoc = ClipMarkdownBuilder.buildDocument(
            ClipMarkdownPayload(
                title: "新摘录",
                createdAt: Date(timeIntervalSince1970: 1_766_510_700),
                content: "较新内容",
                tags: "todo"
            )
        )

        _ = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: root,
            subDirSegments: ["2026", "10"],
            filename: "old.md",
            content: olderDoc
        )
        _ = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: root,
            subDirSegments: [],
            filename: "new.md",
            content: newerDoc
        )

        let initial = ClipVaultBrowser.scan(rootURL: root)
        #expect(initial.pendingCount == 2)
        #expect(initial.archivedCount == 0)
        #expect(initial.items.map(\.title) == ["新摘录", "旧摘录"])

        let archiveDate = Date(timeIntervalSince1970: 1_766_510_700)
        let expectedParts = ClipMarkdownBuilder.formatTimestampParts(archiveDate)
        let archivedRel = try ClipVaultBrowser.archiveClip(
            rootURL: root,
            relativePath: "new.md",
            date: archiveDate
        )
        #expect(archivedRel == "archive/\(expectedParts.year)-\(expectedParts.month)/new.md")

        let afterArchive = ClipVaultBrowser.scan(rootURL: root)
        #expect(afterArchive.pendingCount == 1)
        #expect(afterArchive.archivedCount == 1)
        #expect(afterArchive.items.first(where: { $0.title == "新摘录" })?.isArchived == true)

        // Collision handling when restoring over an existing root file of the same name.
        try "occupied".write(to: root.appendingPathComponent("new.md"), atomically: true, encoding: .utf8)
        let restoredRel = try ClipVaultBrowser.restoreClip(rootURL: root, relativePath: archivedRel)
        #expect(restoredRel == "new-2.md")

        #expect(throws: ClipVaultBrowseError.self) {
            _ = try ClipVaultBrowser.archiveClip(rootURL: root, relativePath: "../outside.md")
        }
    }
}
