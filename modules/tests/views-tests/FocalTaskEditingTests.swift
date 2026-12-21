import Foundation
import Testing
@testable import FocalCore

@Suite("FocalTaskEditingTests")
struct FocalTaskEditingTests {
    @Test("Patch title, status, priority, due, done, est, act, tags, and custom columns losslessly")
    func patchAllAttributesLosslessly() throws {
        let codec = FocalCodec()
        let original = """
        # Project
        - [ ] Old title !p2 due:2026-12-20 est:30m @old #private [owner:: alice] ^aa0001
        - [ ] Untouched task !p1 #keep ^aa0002
        """.data(using: .utf8)!

        let patch = TaskLinePatch(
            anchorID: AnchorID(rawValue: "aa0001")!,
            newStatus: .doing,
            newTitle: "New title",
            newPriority: .p0,
            newDue: "2026-12-31",
            newDone: "2026-12-22",
            newEstimatedMinutes: 60,
            newActualMinutes: 25,
            newTags: ["design", "@mac"],
            customColumnUpdates: ["owner": "bob", "sprint": "S12"]
        )

        let patched = try codec.applyPatches([patch], to: original)
        let parsed = try codec.parseDocument(utf8: patched, projectPath: "inbox.md")
        let edited = try #require(parsed.tasks.first(where: { $0.anchorID.rawValue == "aa0001" }))
        let untouched = try #require(parsed.tasks.first(where: { $0.anchorID.rawValue == "aa0002" }))

        #expect(edited.status == .doing)
        #expect(edited.title == "New title")
        #expect(edited.meta.priority == .p0)
        #expect(edited.meta.due == "2026-12-31")
        #expect(edited.meta.done == "2026-12-22")
        #expect(edited.meta.estimatedMinutes == 60)
        #expect(edited.meta.actualMinutes == 25)
        #expect(edited.meta.isPrivate == true)
        #expect(edited.meta.tags.contains("@design"))
        #expect(edited.meta.tags.contains("@mac"))
        #expect(!edited.meta.tags.contains("@old"))
        #expect(edited.meta.customColumns["owner"] == "bob")
        #expect(edited.meta.customColumns["sprint"] == "S12")
        #expect(untouched.rawLine == "- [ ] Untouched task !p1 #keep ^aa0002")

        let cleared = try codec.applyPatches([
            TaskLinePatch(
                anchorID: AnchorID(rawValue: "aa0001")!,
                clearPriority: true,
                clearDue: true,
                clearDone: true,
                clearEstimatedMinutes: true,
                clearActualMinutes: true,
                newTags: [],
                customColumnUpdates: ["sprint": nil]
            )
        ], to: patched)
        let reparsed = try codec.parseDocument(utf8: cleared, projectPath: "inbox.md")
        let clearedTask = try #require(reparsed.tasks.first(where: { $0.anchorID.rawValue == "aa0001" }))
        #expect(clearedTask.meta.priority == nil)
        #expect(clearedTask.meta.due == nil)
        #expect(clearedTask.meta.done == nil)
        #expect(clearedTask.meta.estimatedMinutes == nil)
        #expect(clearedTask.meta.actualMinutes == nil)
        #expect(clearedTask.meta.isPrivate == true)
        #expect(clearedTask.meta.tags == ["#private"])
        #expect(clearedTask.meta.customColumns["sprint"] == nil)
    }

    @Test("Format, append, remove, and restore task lines preserving CRLF")
    func formatAppendRemoveAndRestoreCRLF() throws {
        let codec = FocalCodec()
        let anchor = AnchorID(rawValue: "bb1234")!
        let formatted = TaskDocumentMutator.formatTaskLine(
            status: .todo,
            title: "Write release notes",
            priority: .p1,
            due: "2026-12-28",
            estimatedMinutes: 45,
            tags: ["docs", "@release"],
            customColumns: ["area": "mac"],
            anchorID: anchor
        )
        #expect(formatted.hasSuffix("^bb1234"))
        #expect(formatted.contains("!p1"))
        #expect(formatted.contains("due:2026-12-28"))
        #expect(formatted.contains("est:45m"))
        #expect(formatted.contains("@docs"))
        #expect(formatted.contains("@release"))
        #expect(formatted.contains("[area:: mac]"))

        let base = Data("- [ ] Existing one ^aa0001\r\n- [ ] Existing two ^aa0002\r\n".utf8)
        let appended = TaskDocumentMutator.appendTaskLine(formatted, to: base)
        #expect(appended.updatedDocument.starts(with: base))
        #expect(String(decoding: appended.insertedBytes, as: UTF8.self).hasSuffix("\r\n"))
        let parsedAppended = try codec.parseDocument(utf8: appended.updatedDocument, projectPath: "inbox.md")
        #expect(parsedAppended.tasks.count == 3)

        let removed = try TaskDocumentMutator.removeTaskLine(anchorID: anchor, from: appended.updatedDocument)
        #expect(removed.updatedDocument == base)

        let restored = TaskDocumentMutator.insertTaskLineBytes(
            removed.removedBytes,
            at: removed.byteOffset,
            into: removed.updatedDocument
        )
        #expect(restored == appended.updatedDocument)
    }

    @Test("ByteUndoJournal round-trips create, patch, and remove with exact bytes")
    func byteUndoJournalRoundTripsCreatePatchRemove() throws {
        let codec = FocalCodec()
        let initial = Data("- [ ] Base task ^aa0001\n".utf8)
        var journal = ByteUndoJournal(maxCapacity: 20, coalesceWindowSeconds: 0)

        let newAnchor = AnchorID(rawValue: "cc9999")!
        let newLine = TaskDocumentMutator.formatTaskLine(
            title: "Created task",
            priority: .p2,
            anchorID: newAnchor
        )
        let appendRes = TaskDocumentMutator.appendTaskLine(newLine, to: initial)
        let createMut = ByteDocumentMutation(
            kind: .appendLine,
            anchorID: newAnchor,
            byteOffset: appendRes.byteOffset,
            lineBytes: appendRes.insertedBytes,
            fileExistedBefore: true
        )
        journal = journal.recordMutation(createMut, filePath: "inbox.md", timestamp: 1, label: "create").journal
        var doc = appendRes.updatedDocument

        let afterCreate = doc
        let patchRes = try journal.applyAndRecord(
            patches: [TaskLinePatch(anchorID: newAnchor, newStatus: .done, newTitle: "Renamed task")],
            to: doc,
            filePath: "inbox.md",
            timestamp: 2,
            label: "patch",
            codec: codec
        )
        doc = patchRes.updatedDocument
        journal = patchRes.journal
        let afterPatch = doc

        let remRes = try TaskDocumentMutator.removeTaskLine(anchorID: newAnchor, from: doc)
        let remMut = ByteDocumentMutation(
            kind: .removeLine,
            anchorID: newAnchor,
            byteOffset: remRes.byteOffset,
            lineBytes: remRes.removedBytes,
            companionArchivePath: "archive/2026-12.md",
            companionArchiveLineBytes: remRes.removedBytes
        )
        journal = journal.recordMutation(remMut, filePath: "inbox.md", timestamp: 3, label: "archive").journal
        doc = remRes.updatedDocument
        #expect(doc == initial)

        let undoArchive = try #require(try journal.applyUndoWithMutations(to: doc, filePath: "inbox.md"))
        doc = undoArchive.document
        journal = undoArchive.journal
        #expect(doc == afterPatch)
        #expect(undoArchive.entry.documentMutation?.companionArchivePath == "archive/2026-12.md")

        let undoPatch = try #require(try journal.applyUndoWithMutations(to: doc, filePath: "inbox.md"))
        doc = undoPatch.document
        journal = undoPatch.journal
        #expect(doc == afterCreate)

        let undoCreate = try #require(try journal.applyUndoWithMutations(to: doc, filePath: "inbox.md"))
        doc = undoCreate.document
        journal = undoCreate.journal
        #expect(doc == initial)

        let redoCreate = try #require(try journal.applyRedoWithMutations(to: doc, filePath: "inbox.md"))
        doc = redoCreate.document
        journal = redoCreate.journal
        #expect(doc == afterCreate)

        let redoPatch = try #require(try journal.applyRedoWithMutations(to: doc, filePath: "inbox.md"))
        doc = redoPatch.document
        journal = redoPatch.journal
        #expect(doc == afterPatch)

        let redoArchive = try #require(try journal.applyRedoWithMutations(to: doc, filePath: "inbox.md"))
        doc = redoArchive.document
        journal = redoArchive.journal
        #expect(doc == initial)
    }

    @Test("Document mutations do not coalesce even inside coalesce window")
    func mutationsDoNotCoalesce() {
        let a = AnchorID(rawValue: "dd0001")!
        let mut = ByteDocumentMutation(
            kind: .appendLine,
            anchorID: a,
            byteOffset: 0,
            lineBytes: Data("- [ ] One ^dd0001\n".utf8)
        )
        var journal = ByteUndoJournal(maxCapacity: 10, coalesceWindowSeconds: 5.0)
        journal = journal.recordMutation(mut, filePath: "inbox.md", timestamp: 10.0, label: "first").journal
        journal = journal.recordMutation(mut, filePath: "inbox.md", timestamp: 10.1, label: "second").journal
        #expect(journal.undoCount == 2)
    }
}
