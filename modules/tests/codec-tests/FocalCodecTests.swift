import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Wave 1A Zero-Alloc Codec Tests")
struct FocalCodecTests {
    private static let codec = FocalCodec()

    private static func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func goldenRepoURL() -> URL {
        repoRoot().appendingPathComponent("modules/fixtures/golden-repo")
    }

    @Test("Parses golden core-engine.md with full DSL coverage")
    func parsesGoldenCoreEngine() throws {
        let path = "areas/work/core-engine.md"
        let url = Self.goldenRepoURL().appendingPathComponent(path)
        let data = try Data(contentsOf: url)
        let doc = try Self.codec.parseDocument(utf8: data, projectPath: path)

        #expect(doc.header.area == "work")
        #expect(doc.header.slug == "core-engine")
        #expect(doc.header.title == "Focal Core Engine")
        #expect(doc.header.frontmatter["owner"] == "focal-team")
        #expect(doc.lineEnding == .lf)
        #expect(doc.sections.map(\.title) == ["Architecture", "Privacy & Recurrence"])
        #expect(doc.tasks.count == 9)

        let first = doc.tasks[0]
        #expect(first.anchorID.rawValue == "0a1b2c")
        #expect(first.status == .done)
        #expect(first.meta.priority == .p0)
        #expect(first.meta.tags == ["@core"])
        #expect(first.meta.due == "2026-12-22")
        #expect(first.meta.done == "2026-12-22")
        #expect(first.meta.estimatedMinutes == 60)
        #expect(first.meta.actualMinutes == 45)
        #expect(first.meta.customColumns["module"] == "domain")
        #expect(first.notes == ["Must keep zero third-party SPM dependencies."])
        #expect(first.parentAnchorID == nil)

        #expect(doc.tasks[1].parentAnchorID?.rawValue == "0a1b2c")
        #expect(doc.tasks[1].indentLevel == 1)
        #expect(doc.tasks[2].status == .canceled)

        let doing = doc.tasks[3]
        #expect(doing.status == .doing)
        #expect(doing.meta.scheduled == "2026-12-22")
        #expect(doing.meta.remind == "2026-12-22T09:00")
        #expect(doing.notes == ["Never use NSRegularExpression inside hot loops."])
        #expect(doc.tasks[5].status == .blocked)

        let priv = doc.tasks[6]
        #expect(priv.meta.isPrivate)
        #expect(priv.meta.requiresPrivacyCircuitBreaker)
        #expect(priv.meta.tags.contains("#private"))

        let local = doc.tasks[7]
        #expect(local.meta.isPrivate)
        #expect(local.meta.requiresPrivacyCircuitBreaker)
        #expect(local.meta.recurrence == "weekly")

        let minimal = doc.tasks[8]
        #expect(minimal.title == "Plain task with minimal fields")
        #expect(minimal.anchorID.rawValue == "3g4h5j")
        #expect(minimal.meta == .empty)
    }

    @Test("Zero-noise single-line patch leaves all non-target lines byte-identical")
    func singleLinePatchZeroNoiseDiff() throws {
        let path = "areas/work/core-engine.md"
        let url = Self.goldenRepoURL().appendingPathComponent(path)
        let original = try Data(contentsOf: url)
        let anchor = AnchorID(rawValue: "1c2d3f")!

        let patched = try Self.codec.applyPatches([
            TaskLinePatch(
                anchorID: anchor,
                newStatus: .done,
                newPriority: .p0,
                newDone: "2026-12-23",
                newActualMinutes: 25,
                customColumnUpdates: ["module": "core-codec", "wave": "1a"]
            )
        ], to: original)

        let origLines = original.split(separator: 0x0A, omittingEmptySubsequences: false)
        let newLines = patched.split(separator: 0x0A, omittingEmptySubsequences: false)
        #expect(origLines.count == newLines.count)

        var diffCount = 0
        for idx in origLines.indices where origLines[idx] != newLines[idx] {
            diffCount += 1
        }
        #expect(diffCount == 1)

        let reparsed = try Self.codec.parseDocument(utf8: patched, projectPath: path)
        let updated = try #require(reparsed.tasks.first(where: { $0.anchorID == anchor }))
        #expect(updated.status == .done)
        #expect(updated.meta.priority == .p0)
        #expect(updated.meta.done == "2026-12-23")
        #expect(updated.meta.actualMinutes == 25)
        #expect(updated.meta.customColumns["module"] == "core-codec")
        #expect(updated.meta.customColumns["wave"] == "1a")
        #expect(updated.rawLine.hasPrefix("  - [x] "))
        #expect(updated.rawLine.hasSuffix("^1c2d3f"))
    }

    @Test("Bottom-up batch patch updates multiple targets and clears optional tokens")
    func bottomUpBatchPatch() throws {
        let path = "areas/work/core-engine.md"
        let original = try Data(contentsOf: Self.goldenRepoURL().appendingPathComponent(path))
        let a1 = AnchorID(rawValue: "0a1b2c")!
        let a2 = AnchorID(rawValue: "2e3f4h")!

        let patched = try Self.codec.applyPatches([
            TaskLinePatch(anchorID: a1, clearPriority: true, clearDue: true, customColumnUpdates: ["module": nil]),
            TaskLinePatch(anchorID: a2, newStatus: .done, newTitle: "Archive local todo repo", newDue: "2026-12-30")
        ], to: original)

        let origLines = original.split(separator: 0x0A, omittingEmptySubsequences: false)
        let newLines = patched.split(separator: 0x0A, omittingEmptySubsequences: false)
        let changedIndices = origLines.indices.filter { origLines[$0] != newLines[$0] }
        #expect(changedIndices.count == 2)

        let doc = try Self.codec.parseDocument(utf8: patched, projectPath: path)
        let t1 = try #require(doc.tasks.first(where: { $0.anchorID == a1 }))
        #expect(t1.meta.priority == nil)
        #expect(t1.meta.due == nil)
        #expect(t1.meta.customColumns["module"] == nil)
        #expect(t1.anchorID == a1)

        let t2 = try #require(doc.tasks.first(where: { $0.anchorID == a2 }))
        #expect(t2.status == .done)
        #expect(t2.title == "Archive local todo repo")
        #expect(t2.meta.due == "2026-12-30")
        #expect(t2.anchorID == a2)
    }

    @Test("Preserves CRLF byte endings losslessly across golden fixture")
    func preservesCRLFLineEndings() throws {
        let path = "areas/personal/crlf-boundary.md"
        let rawFixture = try Data(contentsOf: Self.goldenRepoURL().appendingPathComponent(path))
        let crlfFixture: Data
        if rawFixture.contains(0x0D) {
            crlfFixture = rawFixture
        } else {
            let text = String(decoding: rawFixture, as: UTF8.self)
            crlfFixture = Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        }

        let doc = try Self.codec.parseDocument(utf8: crlfFixture, projectPath: path)
        #expect(doc.lineEnding == .crlf)
        #expect(doc.tasks.count == 2)

        let anchor = AnchorID(rawValue: "9z8y7x")!
        let patched = try Self.codec.applyPatches([
            TaskLinePatch(anchorID: anchor, newStatus: .doing, customColumnUpdates: ["room": "desk"])
        ], to: crlfFixture)

        let patchedText = String(decoding: patched, as: UTF8.self)
        let normalizedBack = patchedText.replacingOccurrences(of: "\r\n", with: "")
        #expect(!normalizedBack.contains("\n"))
        #expect(patchedText.contains("- [-] Keep exact CRLF bytes !p1 @home due:2026-12-23 est:15m [room:: desk] ^9z8y7x\r\n"))
        #expect(patchedText.contains("  > Note line with CRLF ending.\r\n"))
    }

    @Test("Generator produces valid Crockford Base32 anchors and error paths enforce invariants")
    func anchorGeneratorAndErrors() throws {
        let deterministic = CrockfordBase32Generator.encode(value: 1)
        #expect(deterministic.rawValue == "000001")

        var seen: Set<AnchorID> = []
        for _ in 0..<256 {
            let id = Self.codec.generateAnchorID()
            #expect(id.rawValue.count == 6)
            #expect(AnchorID(rawValue: id.rawValue) != nil)
            seen.insert(id)
        }
        #expect(seen.count > 250)

        let doc = Data("- [ ] Sample task ^0a1b2c\n".utf8)
        let missing = AnchorID(rawValue: "zzzzzz")!
        #expect(throws: CodecError.anchorNotFound(missing)) {
            _ = try Self.codec.applyPatches([TaskLinePatch(anchorID: missing, newStatus: .done)], to: doc)
        }

        let stripped = Array("- [ ] Sample task".utf8)
        #expect(throws: CodecError.anchorRemovalForbidden(AnchorID(rawValue: "0a1b2c")!)) {
            try AnchorRelocator.validateAnchorPreservation(
                anchorID: AnchorID(rawValue: "0a1b2c")!,
                patchedLineBytes: stripped
            )
        }

        let badUTF8 = Data([0x2D, 0x20, 0xFF, 0xFE])
        #expect(throws: CodecError.invalidUTF8) {
            _ = try Self.codec.parseDocument(utf8: badUTF8, projectPath: "areas/test/bad.md")
        }
    }

    @Test("Parses 10,000-line benchmark corpus within Release <3ms SLO")
    func benchmarkTenThousandLines() throws {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-10k-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let script = Self.repoRoot().appendingPathComponent("tools/bench/generate_10k_repo.py").path
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [script, "--lines", "10000", "--output", tmpFile.path]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let corpus = try Data(contentsOf: tmpFile)
        // Warm-up pass
        let warmupDoc = try Self.codec.parseDocument(utf8: corpus, projectPath: "areas/bench/tenk.md")
        #expect(warmupDoc.lineCount == 10_000)
        #expect(warmupDoc.tasks.count > 9_900)

        let clock = ContinuousClock()
        var bestParseMs = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let elapsed = try clock.measure {
                let parsed = try Self.codec.parseDocument(utf8: corpus, projectPath: "areas/bench/tenk.md")
                #expect(parsed.tasks.count == warmupDoc.tasks.count)
            }
            let ms = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1e15
            if ms < bestParseMs { bestParseMs = ms }
        }

        let targetAnchor = warmupDoc.tasks[warmupDoc.tasks.count / 2].anchorID
        let patchElapsed = try clock.measure {
            let patched = try Self.codec.applyPatches(
                [TaskLinePatch(anchorID: targetAnchor, newStatus: .done)],
                to: corpus
            )
            #expect(patched.count == corpus.count)
        }
        let patchMs = Double(patchElapsed.components.seconds) * 1000.0
            + Double(patchElapsed.components.attoseconds) / 1e15

        print("BENCH_10K parse_best_ms=\(String(format: "%.3f", bestParseMs)) patch_ms=\(String(format: "%.3f", patchMs)) tasks=\(warmupDoc.tasks.count)")

        #if !DEBUG
        #expect(bestParseMs < 3.0, "Release 10k-line parse exceeded 3ms SLO: \(bestParseMs)ms")
        #expect(patchMs < 0.5, "Release 10k-line single-line patch exceeded 0.5ms SLO: \(patchMs)ms")
        #else
        // Debug builds skip optimizer inlining and bounds-check elimination;
        // strict <3ms parse SLO is enforced under `swift test -c release`.
        #expect(bestParseMs < 250.0)
        #endif
    }
}
