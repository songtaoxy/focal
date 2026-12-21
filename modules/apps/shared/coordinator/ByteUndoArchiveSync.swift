import Foundation
import FocalCore

/// Pure filesystem helpers for `ByteUndoController` archive synchronization.
enum ByteUndoArchiveSync {
    static func appendToArchive(
        removedLineBytes: Data,
        archiveURL: URL,
        monthKey: String?
    ) throws -> (updatedArchive: Data, insertedBytes: Data) {
        let existing = (try? Data(contentsOf: archiveURL)) ?? Data()
        var base = existing
        if base.isEmpty, let monthKey {
            base = Data("# Archive \(monthKey)\n\n".utf8)
        }
        let text = String(decoding: removedLineBytes, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        let appended = TaskDocumentMutator.appendTaskLine(text, to: base)
        try AtomicFileWriter.write(appended.updatedDocument, to: archiveURL)
        return (appended.updatedDocument, appended.insertedBytes)
    }

    static func syncAfterUndo(
        entry: ByteUndoEntry,
        repoRootURL: URL,
        onReindex: ByteUndoController.ReindexHandler?
    ) async throws {
        guard let mutation = entry.documentMutation,
              let archiveRel = mutation.companionArchivePath else { return }
        let archiveURL = try validateArchiveURL(archiveRel, repoRootURL: repoRootURL)
        guard FileManager.default.fileExists(atPath: archiveURL.path) else { return }
        let archiveData = try Data(contentsOf: archiveURL)
        let cleaned = TaskDocumentMutator.removeAnchorLineIfPresent(anchorID: mutation.anchorID, from: archiveData)
        try AtomicFileWriter.write(cleaned, to: archiveURL)
        if let onReindex { try await onReindex(archiveURL, archiveRel, cleaned) }
    }

    static func syncAfterRedo(
        entry: ByteUndoEntry,
        repoRootURL: URL,
        onReindex: ByteUndoController.ReindexHandler?
    ) async throws {
        guard let mutation = entry.documentMutation,
              let archiveRel = mutation.companionArchivePath,
              let archiveLine = mutation.companionArchiveLineBytes else { return }
        let archiveURL = try validateArchiveURL(archiveRel, repoRootURL: repoRootURL)
        let existing = (try? Data(contentsOf: archiveURL)) ?? Data()
        let lineText = String(decoding: archiveLine, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        let updated = TaskDocumentMutator.appendTaskLine(lineText, to: existing).updatedDocument
        try AtomicFileWriter.write(updated, to: archiveURL)
        if let onReindex { try await onReindex(archiveURL, archiveRel, updated) }
    }

    private static func validateArchiveURL(_ relativePath: String, repoRootURL: URL) throws -> URL {
        do {
            return repoRootURL.appendingPathComponent(try AtomicFileWriter.validateRelativePath(relativePath))
        } catch {
            throw ByteUndoControllerError.invalidRelativePath(relativePath)
        }
    }
}
