import Foundation
import Testing
@testable import FocalCore

@Suite("FocalClipVaultTests")
struct FocalClipVaultTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-clip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Builds desktop-clip-md compatible 11-field Frontmatter, CJK filename, thought, and quote")
    func buildsDesktopClipCompatibleMarkdown() {
        let tokyoTZ = TimeZone(secondsFromGMT: 9 * 3600) ?? .gmt
        let fixedDate = Date(timeIntervalSince1970: 1_766_510_700) // deterministic epoch
        let parts = ClipMarkdownBuilder.formatTimestampParts(fixedDate, timeZone: tokyoTZ)

        let filename = ClipMarkdownBuilder.buildBaseFilename(
            title: "Swift 6 并发与 iCloud 原子摘录!",
            excerpt: "正文内容",
            createdAt: fixedDate,
            timeZone: tokyoTZ
        )
        #expect(filename == "\(parts.stamp)-swift-6-并发与-icloud-原子摘录.md")

        let payload = ClipMarkdownPayload(
            title: "",
            createdAt: fixedDate,
            sourceUrl: "",
            sourceTitle: "架构笔记",
            site: "safari",
            selectionType: .paragraph,
            content: "# 核心结论\n\n纯文本 Markdown 是跨设备唯一事实源。",
            thought: "在 iPhone 上复制后一键落盘 iCloud。",
            tags: "#架构, iOS，iCloud, 架构",
            quoteExcerpt: true,
            sourceType: "ios",
            sourceApp: "Safari",
            sourceBundleId: "com.apple.mobilesafari"
        )
        let doc = ClipMarkdownBuilder.buildDocument(payload, timeZone: tokyoTZ)

        #expect(doc.contains("title: \"核心结论\""))
        #expect(doc.contains("created_at: \"\(parts.isoLocal)\""))
        #expect(doc.contains("source_type: \"ios\""))
        #expect(doc.contains("source_app: \"Safari\""))
        #expect(doc.contains("source_bundle_id: \"com.apple.mobilesafari\""))
        #expect(doc.contains("has_thought: true"))
        #expect(doc.contains("tags: [\"架构\", \"iOS\", \"iCloud\"]"))
        #expect(doc.contains("> # 核心结论"))
        #expect(doc.contains("## 感想\n\n在 iPhone 上复制后一键落盘 iCloud。"))
        #expect(doc.contains("来源：架构笔记 · 摘录时间：\(parts.isoLocal)"))
    }

    @Test("Converts rich HTML clipboard payload to clean Markdown")
    func convertsHTMLToMarkdown() {
        let html = """
        <div>
          <h2>性能硬预算</h2>
          <p>主线程开销必须 <strong>&lt; 2.5ms</strong>，支持 <code>mmap</code> 零拷贝。</p>
          <ul><li>零外部依赖</li><li><em>120Hz</em> 触觉反馈</li></ul>
          <pre><code class="language-swift">let ok = true</code></pre>
        </div>
        """
        let md = ClipHTMLToMarkdown.convert(html)
        #expect(md.contains("## 性能硬预算"))
        #expect(md.contains("**< 2.5ms**"))
        #expect(md.contains("`mmap`"))
        #expect(md.contains("- 零外部依赖"))
        #expect(md.contains("- *120Hz* 触觉反馈"))
        #expect(md.contains("```swift\nlet ok = true\n```"))
    }

    @Test("Atomic O_EXCL writer resolves filename collisions and detects 3-tier SHA-256 duplicates")
    func atomicWriteCollisionAndThreeTierDeduplication() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let payload = ClipMarkdownPayload(
            createdAt: Date(timeIntervalSince1970: 1_766_510_700),
            site: "safari",
            content: "重要摘录：终端非对称协同与物理隔离同步。",
            thought: "值得反复回顾",
            tags: "focal, sync"
        )
        let doc = ClipMarkdownBuilder.buildDocument(payload)

        let first = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: root,
            subDirSegments: ["2026", "12"],
            filename: "20261224-024500-重要摘录.md",
            content: doc,
            coordinateForICloud: true
        )
        #expect(first.finalFilename == "20261224-024500-重要摘录.md")
        #expect(first.relativePath == "2026/12/20261224-024500-重要摘录.md")

        let second = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: root,
            subDirSegments: ["2026", "12"],
            filename: "20261224-024500-重要摘录.md",
            content: doc,
            coordinateForICloud: false
        )
        #expect(second.finalFilename == "20261224-024500-重要摘录-2.md")

        let dirIndex = ClipAtomicVaultWriter.buildDirectoryBodyHashIndex(
            rootURL: root,
            subDirSegments: ["2026", "12"]
        )
        let bodyHash = ClipDeduplicator.computeNormalizedBodyHash(fromDocument: doc)
        #expect(!bodyHash.isEmpty)

        let dirMatch = ClipDeduplicator.findMatch(
            fingerprint: "non-existent-fp",
            contentHash: bodyHash,
            entries: [],
            directoryHashIndex: dirIndex
        )
        #expect(dirMatch?.kind == .directoryScan)

        let fp1 = ClipDeduplicator.computeFingerprint(
            ClipFingerprintInput(excerpt: "abc", tags: "b, a")
        )
        let fp2 = ClipDeduplicator.computeFingerprint(
            ClipFingerprintInput(excerpt: "  abc \r\n", tags: "a，b")
        )
        #expect(fp1 == fp2)
    }
}
