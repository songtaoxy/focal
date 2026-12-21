import Foundation
import FocalCore

/// Immutable UI-facing summary of the byte-level Undo/Redo stacks.
public struct ByteUndoState: Sendable, Equatable {
    public let canUndo: Bool
    public let canRedo: Bool
    public let undoCount: Int
    public let redoCount: Int
    public let latestUndoLabel: String?
    public let latestRedoLabel: String?

    public static let empty = ByteUndoState(
        canUndo: false,
        canRedo: false,
        undoCount: 0,
        redoCount: 0,
        latestUndoLabel: nil,
        latestRedoLabel: nil
    )

    public init(
        canUndo: Bool,
        canRedo: Bool,
        undoCount: Int,
        redoCount: Int,
        latestUndoLabel: String?,
        latestRedoLabel: String?
    ) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.undoCount = undoCount
        self.redoCount = redoCount
        self.latestUndoLabel = latestUndoLabel
        self.latestRedoLabel = latestRedoLabel
    }
}

/// Errors emitted by `ByteUndoController` during atomic patch/undo/redo persistence.
public enum ByteUndoControllerError: Error, Sendable, Equatable {
    case invalidRelativePath(String)
    case fileNotFound(String)
}

/// Actor driving `ByteUndoJournal` + `FocalCodec` with atomic write-back and incremental reindex.
/// Performs all filesystem I/O strictly off `@MainActor`.
public actor ByteUndoController {
    public typealias ReindexHandler = @Sendable (_ fileURL: URL, _ relativePath: String, _ updatedBytes: Data) async throws -> Void

    public let repoRootURL: URL
    public let codec: FocalCodec

    private var journal: ByteUndoJournal
    private var onReindexFile: ReindexHandler?

    public init(
        repoRootURL: URL,
        codec: FocalCodec = FocalCodec(),
        maxCapacity: Int = 100,
        coalesceWindowSeconds: TimeInterval = 0.75,
        onReindexFile: ReindexHandler? = nil
    ) {
        self.repoRootURL = repoRootURL.standardizedFileURL
        self.codec = codec
        self.journal = ByteUndoJournal(
            maxCapacity: maxCapacity,
            coalesceWindowSeconds: coalesceWindowSeconds
        )
        self.onReindexFile = onReindexFile
    }

    /// Attaches or replaces the incremental reindex hook invoked after every atomic write-back.
    public func setReindexHandler(_ handler: ReindexHandler?) {
        self.onReindexFile = handler
    }

    /// Returns an immutable summary of current undo/redo availability.
    public func state(filePath: String? = nil, scope: String? = nil) -> ByteUndoState {
        let undos = journal.undoEntries(filePath: filePath, scope: scope)
        let redos = journal.redoEntries(filePath: filePath, scope: scope)
        return ByteUndoState(
            canUndo: !undos.isEmpty,
            canRedo: !redos.isEmpty,
            undoCount: undos.count,
            redoCount: redos.count,
            latestUndoLabel: undos.last?.label,
            latestRedoLabel: redos.last?.label
        )
    }

    /// Applies `patches` via `FocalCodec`, records byte slices, writes atomically, and triggers reindex.
    @discardableResult
    public func applyAndRecord(
        patches: [TaskLinePatch],
        relativeFilePath: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        label: String = ""
    ) async throws -> ByteUndoEntry {
        let fileURL = try resolveFileURL(relativePath: relativeFilePath)
        let currentData = try Self.readDocumentBytes(at: fileURL, relativePath: relativeFilePath)
        let result = try journal.applyAndRecord(
            patches: patches,
            to: currentData,
            filePath: relativeFilePath,
            scope: scope,
            timestamp: timestamp,
            label: label,
            codec: codec
        )
        try AtomicFileWriter.write(result.updatedDocument, to: fileURL)
        self.journal = result.journal
        if let onReindexFile {
            try await onReindexFile(fileURL, relativeFilePath, result.updatedDocument)
        }
        return result.entry
    }

    /// Reverts the latest matching undo entry with zero diff on untouched lines and triggers reindex.
    @discardableResult
    public func undo(filePath: String? = nil, scope: String? = nil) async throws -> ByteUndoEntry? {
        guard let candidate = journal.undoEntries(filePath: filePath, scope: scope).last else {
            return nil
        }
        let fileURL = try resolveFileURL(relativePath: candidate.filePath)
        let currentData = try Self.readDocumentBytes(at: fileURL, relativePath: candidate.filePath)
        guard let applied = try journal.applyUndoWithMutations(
            to: currentData,
            filePath: candidate.filePath,
            scope: candidate.scope
        ) else {
            return nil
        }
        try AtomicFileWriter.write(applied.document, to: fileURL)
        self.journal = applied.journal
        if let onReindexFile {
            try await onReindexFile(fileURL, candidate.filePath, applied.document)
        }
        try await ByteUndoArchiveSync.syncAfterUndo(entry: applied.entry, repoRootURL: repoRootURL, onReindex: onReindexFile)
        return applied.entry
    }

    /// Reapplies the latest matching redo entry with zero diff on untouched lines and triggers reindex.
    @discardableResult
    public func redo(filePath: String? = nil, scope: String? = nil) async throws -> ByteUndoEntry? {
        guard let candidate = journal.redoEntries(filePath: filePath, scope: scope).last else {
            return nil
        }
        let fileURL = try resolveFileURL(relativePath: candidate.filePath)
        let currentData = try Self.readDocumentBytes(at: fileURL, relativePath: candidate.filePath)
        guard let applied = try journal.applyRedoWithMutations(
            to: currentData,
            filePath: candidate.filePath,
            scope: candidate.scope
        ) else {
            return nil
        }
        try AtomicFileWriter.write(applied.document, to: fileURL)
        self.journal = applied.journal
        if let onReindexFile {
            try await onReindexFile(fileURL, candidate.filePath, applied.document)
        }
        try await ByteUndoArchiveSync.syncAfterRedo(entry: applied.entry, repoRootURL: repoRootURL, onReindex: onReindexFile)
        return applied.entry
    }

    /// Appends a formatted task line (creating the target file if needed), records undo, and reindexes.
    @discardableResult
    public func appendTaskLine(
        anchorID: AnchorID,
        lineContent: String,
        relativeFilePath: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        label: String = ""
    ) async throws -> ByteUndoEntry {
        let fileURL = try resolveFileURL(relativePath: relativeFilePath)
        let existed = FileManager.default.fileExists(atPath: fileURL.path)
        let currentData = existed ? try Data(contentsOf: fileURL) : Data()
        let appended = TaskDocumentMutator.appendTaskLine(lineContent, to: currentData)
        try AtomicFileWriter.write(appended.updatedDocument, to: fileURL)
        let mutation = ByteDocumentMutation(
            kind: .appendLine, anchorID: anchorID, byteOffset: appended.byteOffset,
            lineBytes: appended.insertedBytes, fileExistedBefore: existed
        )
        let recorded = journal.recordMutation(mutation, filePath: relativeFilePath, scope: scope, timestamp: timestamp, label: label)
        self.journal = recorded.journal
        if let onReindexFile {
            try await onReindexFile(fileURL, relativeFilePath, appended.updatedDocument)
        }
        return recorded.entry
    }

    /// Removes a single task line, optionally copying it to an archive file, records undo, and reindexes.
    @discardableResult
    public func removeTaskLine(
        anchorID: AnchorID,
        relativeFilePath: String,
        companionArchivePath: String? = nil,
        archiveMonthKey: String? = nil,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        label: String = ""
    ) async throws -> ByteUndoEntry {
        let fileURL = try resolveFileURL(relativePath: relativeFilePath)
        let currentData = try Self.readDocumentBytes(at: fileURL, relativePath: relativeFilePath)
        let removed = try TaskDocumentMutator.removeTaskLine(anchorID: anchorID, from: currentData)
        var archiveLineBytes: Data?
        if let archiveRel = companionArchivePath {
            let archiveURL = try resolveFileURL(relativePath: archiveRel)
            let synced = try ByteUndoArchiveSync.appendToArchive(
                removedLineBytes: removed.removedBytes, archiveURL: archiveURL, monthKey: archiveMonthKey
            )
            archiveLineBytes = synced.insertedBytes
            if let onReindexFile {
                try await onReindexFile(archiveURL, archiveRel, synced.updatedArchive)
            }
        }
        try AtomicFileWriter.write(removed.updatedDocument, to: fileURL)
        let mutation = ByteDocumentMutation(
            kind: .removeLine, anchorID: anchorID, byteOffset: removed.byteOffset,
            lineBytes: removed.removedBytes, fileExistedBefore: true,
            companionArchivePath: companionArchivePath, companionArchiveLineBytes: archiveLineBytes
        )
        let recorded = journal.recordMutation(mutation, filePath: relativeFilePath, scope: scope, timestamp: timestamp, label: label)
        self.journal = recorded.journal
        if let onReindexFile {
            try await onReindexFile(fileURL, relativeFilePath, removed.updatedDocument)
        }
        return recorded.entry
    }

    /// Clears all recorded undo and redo entries.
    public func clear() {
        self.journal = ByteUndoJournal(
            maxCapacity: journal.maxCapacity,
            coalesceWindowSeconds: journal.coalesceWindowSeconds
        )
    }

    private func resolveFileURL(relativePath: String) throws -> URL {
        let validated: String
        do {
            validated = try AtomicFileWriter.validateRelativePath(relativePath)
        } catch {
            throw ByteUndoControllerError.invalidRelativePath(relativePath)
        }
        return repoRootURL.appendingPathComponent(validated)
    }

    private static func readDocumentBytes(at url: URL, relativePath: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ByteUndoControllerError.fileNotFound(relativePath)
        }
        return try Data(contentsOf: url)
    }
}
