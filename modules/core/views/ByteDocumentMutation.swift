import Foundation

/// Byte-exact description of a task creation, removal, or archive mutation for lossless Undo/Redo.
public struct ByteDocumentMutation: Sendable, Equatable, Hashable, Codable {
    public enum Kind: String, Sendable, Equatable, Hashable, Codable {
        case appendLine
        case removeLine
    }

    public let kind: Kind
    public let anchorID: AnchorID
    public let byteOffset: Int
    public let lineBytes: Data
    public let fileExistedBefore: Bool
    public let companionArchivePath: String?
    public let companionArchiveLineBytes: Data?

    public init(
        kind: Kind,
        anchorID: AnchorID,
        byteOffset: Int,
        lineBytes: Data,
        fileExistedBefore: Bool = true,
        companionArchivePath: String? = nil,
        companionArchiveLineBytes: Data? = nil
    ) {
        self.kind = kind
        self.anchorID = anchorID
        self.byteOffset = byteOffset
        self.lineBytes = lineBytes
        self.fileExistedBefore = fileExistedBefore
        self.companionArchivePath = companionArchivePath
        self.companionArchiveLineBytes = companionArchiveLineBytes
    }
}

public extension ByteUndoJournal {
    /// Records a line-level creation/removal/archive mutation without coalescing unrelated entries.
    func recordMutation(
        _ mutation: ByteDocumentMutation,
        filePath: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        label: String = ""
    ) -> (entry: ByteUndoEntry, journal: ByteUndoJournal) {
        let entry = ByteUndoEntry(
            filePath: filePath,
            scope: scope,
            timestamp: timestamp,
            patches: [],
            inversePatches: [],
            lineSlices: [],
            label: label,
            documentMutation: mutation
        )
        return (entry, recording(entry))
    }

    /// Reverts the latest matching entry, handling both in-place patches and document mutations.
    func applyUndoWithMutations(
        to document: Data,
        filePath: String? = nil,
        scope: String? = nil
    ) throws -> (document: Data, entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let popped = undo(filePath: filePath, scope: scope) else { return nil }
        let updated: Data
        if let mutation = popped.entry.documentMutation {
            switch mutation.kind {
            case .appendLine:
                updated = TaskDocumentMutator.removeAnchorLineIfPresent(anchorID: mutation.anchorID, from: document)
            case .removeLine:
                updated = TaskDocumentMutator.insertTaskLineBytes(
                    mutation.lineBytes,
                    at: mutation.byteOffset,
                    into: document
                )
            }
        } else {
            updated = try Self.applySlices(popped.entry.lineSlices, to: document, useAfter: false)
        }
        return (updated, popped.entry, popped.journal)
    }

    /// Reapplies the latest matching entry, handling both in-place patches and document mutations.
    func applyRedoWithMutations(
        to document: Data,
        filePath: String? = nil,
        scope: String? = nil
    ) throws -> (document: Data, entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let popped = redo(filePath: filePath, scope: scope) else { return nil }
        let updated: Data
        if let mutation = popped.entry.documentMutation {
            switch mutation.kind {
            case .appendLine:
                let text = String(decoding: mutation.lineBytes, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
                updated = TaskDocumentMutator.appendTaskLine(text, to: document).updatedDocument
            case .removeLine:
                updated = TaskDocumentMutator.removeAnchorLineIfPresent(anchorID: mutation.anchorID, from: document)
            }
        } else {
            updated = try Self.applySlices(popped.entry.lineSlices, to: document, useAfter: true)
        }
        return (updated, popped.entry, popped.journal)
    }
}
