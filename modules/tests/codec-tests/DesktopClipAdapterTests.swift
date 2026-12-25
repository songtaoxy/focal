import FocalCore
import Foundation
import Testing

@Suite("DesktopClipAdapterTests")
struct DesktopClipAdapterTests {
    @Test("Detects AI chat, editor, and terminal adapters with language inference")
    func detectAdaptersAndLanguageInference() {
        let ai = ClipAppAdapters.detectAdapter(appName: "Claude", bundleId: "com.anthropic.claudefordesktop")
        #expect(ai.kind == .aiChat)
        #expect(ai.site == "claude")

        let editor = ClipAppAdapters.detectAdapter(appName: "Cursor", bundleId: "com.todesktop.230313mzl4w4u92")
        #expect(editor.kind == .codeEditor)
        #expect(editor.site == "cursor")

        let term = ClipAppAdapters.detectAdapter(appName: "Ghostty", bundleId: "com.mitchellh.ghostty")
        #expect(term.kind == .terminal)
        #expect(term.site == "ghostty")

        #expect(ClipAppAdapters.inferLanguage(fromWindowTitle: "FocalMacApp.swift — Focal") == "swift")
        #expect(ClipAppAdapters.inferLanguage(fromWindowTitle: "README.md — Focal") == nil)
    }

    @Test("Strips AI chat buttons while preserving code language and content")
    func aiChatHTMLCleanupStripsButtonsAndPreservesCodeLanguage() {
        let html = """
        <div class="code-block-header"><span>swift</span><button>Copy code</button></div>
        <pre><code>let x = 1</code></pre>
        """
        let meta = ClipSourceMeta(sourceApp: "ChatGPT", sourceBundleId: "com.openai.chat")
        let out = ClipAppAdapters.adaptContent(
            html: html,
            plainText: "Copy code\nlet x = 1",
            sourceMeta: meta,
            selectionType: .paragraph
        )
        #expect(out.adapterKind == .aiChat)
        #expect(!out.markdownExcerpt.contains("Copy code"))
        #expect(!out.plainTextExcerpt.contains("Copy code"))
        #expect(out.markdownExcerpt.contains("let x = 1"))
    }

    @Test("Formats editor and terminal excerpts with inferred language fences")
    func editorAndTerminalFormatting() {
        let editorMeta = ClipSourceMeta(
            sourceApp: "Visual Studio Code",
            sourceBundleId: "com.microsoft.VSCode",
            windowTitle: "main.py — project"
        )
        let editorOut = ClipAppAdapters.adaptContent(
            html: nil,
            plainText: "    def hi():\n        return 42",
            sourceMeta: editorMeta,
            selectionType: .paragraph
        )
        #expect(editorOut.inferredLanguage == "python")
        #expect(editorOut.plainTextExcerpt == "def hi():\n    return 42")
        #expect(editorOut.markdownExcerpt.hasPrefix("```python\n"))

        let termMeta = ClipSourceMeta(
            sourceApp: "Terminal",
            sourceBundleId: "com.apple.Terminal",
            windowTitle: "zsh — focal"
        )
        let termOut = ClipAppAdapters.adaptContent(
            html: nil,
            plainText: "make -C ops verify",
            sourceMeta: termMeta,
            selectionType: .sentence
        )
        #expect(termOut.markdownExcerpt == "```zsh\nmake -C ops verify\n```")
    }

    @Test("Extracts sentence context and decodes legacy ClipSettings defaults")
    func contextExtractionAndBackwardCompatibleSettings() throws {
        let sentence = ClipContextExtractor.extractSentenceContext(
            fullText: "First sentence. Swift 6 enforces strict concurrency safely. Last one.",
            selectedText: "strict concurrency"
        )
        #expect(sentence == "Swift 6 enforces strict concurrency safely.")
        #expect(ClipContextExtractor.classifySelection("concurrency") == .word)
        #expect(ClipContextExtractor.classifySelection("Version 2.1 works.") == .sentence)

        let legacyJSON = #"{"dirMode":"site","defaultTags":"work","quoteExcerpt":true}"#
        let decoded = try JSONDecoder().decode(ClipSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.dirMode == .site)
        #expect(decoded.defaultTags == "work")
        #expect(decoded.quoteExcerpt == true)
        #expect(decoded.macHotkeyEnabled == true)
        #expect(decoded.macSelectionPopoverEnabled == true)
    }
}
