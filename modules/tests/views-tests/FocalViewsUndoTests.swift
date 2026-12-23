import Foundation
import Testing
@testable import FocalCore

@Suite("FocalViewsUndoTests")
struct FocalViewsUndoTests {
    @Test("Multi-step undo/redo byte exact with CRLF and anchors")
    func multiStepUndoRedoByteExactWithCRLFAndAnchors() throws {
        let codec = FocalCodec()
        let original = Data((
            "---\r\ntitle: Demo\r\n---\r\n## Work\r\n" +
            "- [ ] Parent task !p1 due:2026-12-28 ^ab12cd\r\n" +
            "  - [ ] Child task !p2 [module:: ui] ^ef34gh\r\n" +
            "  > Preserve this note verbatim\r\n" +
            "- [ ] Untouched row !p3 ^jk56mn\r\n"
        ).utf8)
        let parentID = try #require(AnchorID(rawValue: "ab12cd"))
        let childID = try #require(AnchorID(rawValue: "ef34gh"))
        let journal0 = ByteUndoJournal(maxCapacity: 10, coalesceWindowSeconds: 0.75)

        let step1 = try journal0.applyAndRecord(
            patches: [TaskLinePatch(anchorID: parentID, newStatus: .doing, newPriority: .p0)],
            to: original, filePath: "areas/work/demo.md", scope: "grid",
            timestamp: 100.0, label: "parent doing p0", codec: codec
        )
        let step2 = try step1.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: childID, newStatus: .done, newTitle: "Child finished", customColumnUpdates: ["module": "core"])],
            to: step1.updatedDocument, filePath: "areas/work/demo.md", scope: "grid",
            timestamp: 105.0, label: "child done", codec: codec
        )
        #expect(step2.journal.undoCount == 2)
        assertUntouchedLinesEqual(original: original, candidate: step2.updatedDocument, touched: ["ab12cd", "ef34gh"])

        let inv1 = step1.journal.generateInversePatches(for: step1.entry, codec: codec)
        #expect(inv1.first?.newStatus == .todo)
        #expect(inv1.first?.newPriority == .p1)

        let undo2 = try #require(try step2.journal.applyUndo(to: step2.updatedDocument))
        #expect(undo2.document == step1.updatedDocument)
        let undo1 = try #require(try undo2.journal.applyUndo(to: undo2.document))
        #expect(undo1.document == original)
        #expect(undo1.journal.redoCount == 2)

        let redo1 = try #require(try undo1.journal.applyRedo(to: undo1.document))
        #expect(redo1.document == step1.updatedDocument)
        let redo2 = try #require(try redo1.journal.applyRedo(to: redo1.document))
        #expect(redo2.document == step2.updatedDocument)
        #expect(!redo2.journal.canRedo)
    }

    @Test("Coalescing, max capacity, scoping, and redo clear")
    func coalescingCapacityScopeAndRedoClear() throws {
        let codec = FocalCodec()
        let anchorA = try #require(AnchorID(rawValue: "aa11bb"))
        let anchorB = try #require(AnchorID(rawValue: "cc22dd"))
        let doc = Data("- [ ] Alpha !p2 ^aa11bb\n- [ ] Beta !p2 due:2026-12-31 ^cc22dd\n".utf8)
        let journal = ByteUndoJournal(maxCapacity: 2, coalesceWindowSeconds: 1.0)

        let r1 = try journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newTitle: "Alpha 1")],
            to: doc, filePath: "a.md", scope: "editor", timestamp: 10.0, codec: codec
        )
        let r2 = try r1.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newTitle: "Alpha 2")],
            to: r1.updatedDocument, filePath: "a.md", scope: "editor", timestamp: 10.4, codec: codec
        )
        #expect(r2.journal.undoCount == 1)
        let undone = try #require(try r2.journal.applyUndo(to: r2.updatedDocument))
        #expect(undone.document == doc)

        let branch = try undone.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorB, newPriority: .p0, clearDue: true)],
            to: doc, filePath: "b.md", scope: "grid", timestamp: 20.0, codec: codec
        )
        #expect(branch.journal.redoCount == 0)
        let invB = branch.journal.generateInversePatches(for: branch.entry, codec: codec)
        #expect(invB.first?.newPriority == .p2)
        #expect(invB.first?.newDue == "2026-12-31")
        #expect(!branch.journal.canUndo(filePath: "a.md", scope: "editor"))
        #expect(branch.journal.canUndo(filePath: "b.md", scope: "grid"))

        let r3 = try branch.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newStatus: .doing)],
            to: branch.updatedDocument, filePath: "a.md", scope: "s1", timestamp: 30.0, codec: codec
        )
        let r4 = try r3.journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: anchorA, newStatus: .done)],
            to: r3.updatedDocument, filePath: "a.md", scope: "s2", timestamp: 40.0, codec: codec
        )
        #expect(r4.journal.undoCount == 2)
        #expect(r4.journal.undoEntries.map(\.scope) == ["s1", "s2"])
    }

    @Test("Anchor removal rejected in undo slice")
    func anchorRemovalRejectedInUndoSlice() throws {
        let anchor = try #require(AnchorID(rawValue: "zz99xx"))
        let doc = Data("- [ ] Keep anchor ^zz99xx\n".utf8)
        let bad = ByteLineSlice(
            anchorID: anchor, lineNumber: 1, contentStart: 0, contentEnd: doc.count - 1,
            hasCRLF: false, beforeBytes: Data("- [ ] Stripped".utf8), afterBytes: Data("- [ ] Keep anchor ^zz99xx".utf8)
        )
        #expect(throws: CodecError.anchorRemovalForbidden(anchor)) {
            _ = try ByteUndoJournal.applySlices([bad], to: doc, useAfter: false)
        }
    }

    private func assertUntouchedLinesEqual(original: Data, candidate: Data, touched: Set<String>) {
        let origLines = splitLines(original), candLines = splitLines(candidate)
        #expect(origLines.count == candLines.count)
        for (orig, cand) in zip(origLines, candLines) {
            let text = String(decoding: orig, as: UTF8.self)
            if !touched.contains(where: { text.contains("^\($0)") }) {
                #expect(orig == cand, "Untouched line mutated: \(text)")
            }
        }
    }

    private func splitLines(_ data: Data) -> [Data] {
        var lines: [Data] = [], start = data.startIndex
        for idx in data.indices where data[idx] == 0x0A {
            let next = data.index(after: idx)
            lines.append(data[start..<next]); start = next
        }
        if start < data.endIndex { lines.append(data[start..<data.endIndex]) }
        return lines
    }
}
