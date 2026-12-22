import FocalCore
import Foundation

/// Single file creation, update, move, or deletion captured for lossless Path C Undo/Redo.
public struct PathCFileMutation: Sendable, Equatable {
    public let relativePath: String
    public let beforeBytes: Data?
    public let afterBytes: Data?

    public init(relativePath: String, beforeBytes: Data?, afterBytes: Data?) {
        self.relativePath = relativePath
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
    }
}

/// Recorded Path C multi-file transaction (supports create, patch, body edit, move subtree, archive subtree).
public struct PathCFileUndoEntry: Sendable, Equatable {
    public let id: UUID
    public let label: String
    public let scope: String
    public let timestamp: TimeInterval
    public let mutations: [PathCFileMutation]

    public init(
        id: UUID = UUID(),
        label: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        mutations: [PathCFileMutation]
    ) {
        self.id = id
        self.label = label
        self.scope = scope
        self.timestamp = timestamp
        self.mutations = mutations
    }

    /// Converts this file-level entry into a lightweight `ByteUndoEntry` summary for API compatibility.
    public func toSummaryEntry(anchorID: AnchorID? = nil) -> ByteUndoEntry {
        let primaryPath = mutations.first?.relativePath ?? "inbox"
        let patches: [TaskLinePatch] = anchorID.map { [TaskLinePatch(anchorID: $0)] } ?? []
        return ByteUndoEntry(
            filePath: primaryPath,
            scope: scope,
            patches: patches,
            inversePatches: patches,
            lineSlices: [],
            label: label
        )
    }
}

/// Actor managing bounded file-level Undo/Redo stacks for Path C single-task and `_project.md` operations.
public actor PathCFileUndoController {
    public let repoRootURL: URL
    private let maxCapacity: Int
    private var undoStack: [PathCFileUndoEntry] = []
    private var redoStack: [PathCFileUndoEntry] = []

    public init(repoRootURL: URL, maxCapacity: Int = 100) {
        self.repoRootURL = repoRootURL.standardizedFileURL
        self.maxCapacity = max(1, maxCapacity)
    }

    public func record(_ entry: PathCFileUndoEntry) {
        guard !entry.mutations.isEmpty else { return }
        undoStack.append(entry)
        if undoStack.count > maxCapacity {
            undoStack.removeFirst(undoStack.count - maxCapacity)
        }
        redoStack.removeAll()
    }

    public func state(scope: String? = nil) -> ByteUndoState {
        let undos = scope == nil ? undoStack : undoStack.filter { $0.scope == scope }
        let redos = scope == nil ? redoStack : redoStack.filter { $0.scope == scope }
        return ByteUndoState(
            canUndo: !undos.isEmpty,
            canRedo: !redos.isEmpty,
            undoCount: undos.count,
            redoCount: redos.count,
            latestUndoLabel: undos.last?.label,
            latestRedoLabel: redos.last?.label
        )
    }

    public func latestUndoTimestamp(scope: String? = nil) -> TimeInterval? {
        let filtered = scope == nil ? undoStack : undoStack.filter { $0.scope == scope }
        return filtered.last?.timestamp
    }

    public func latestRedoTimestamp(scope: String? = nil) -> TimeInterval? {
        let filtered = scope == nil ? redoStack : redoStack.filter { $0.scope == scope }
        return filtered.last?.timestamp
    }

    @discardableResult
    public func undo(scope: String? = nil) throws -> PathCFileUndoEntry? {
        guard let idx = undoStack.lastIndex(where: { scope == nil || $0.scope == scope }) else {
            return nil
        }
        let entry = undoStack[idx]
        for mutation in entry.mutations.reversed() {
            try apply(bytes: mutation.beforeBytes, toRelativePath: mutation.relativePath)
        }
        undoStack.remove(at: idx)
        redoStack.append(entry)
        return entry
    }

    @discardableResult
    public func redo(scope: String? = nil) throws -> PathCFileUndoEntry? {
        guard let idx = redoStack.lastIndex(where: { scope == nil || $0.scope == scope }) else {
            return nil
        }
        let entry = redoStack[idx]
        for mutation in entry.mutations {
            try apply(bytes: mutation.afterBytes, toRelativePath: mutation.relativePath)
        }
        redoStack.remove(at: idx)
        undoStack.append(entry)
        return entry
    }

    public func readBytes(relativePath: String) throws -> Data? {
        let valid = try AtomicFileWriter.validateRelativePath(relativePath)
        let url = repoRootURL.appendingPathComponent(valid)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private func apply(bytes: Data?, toRelativePath relativePath: String) throws {
        let valid = try AtomicFileWriter.validateRelativePath(relativePath)
        let url = repoRootURL.appendingPathComponent(valid)
        let fm = FileManager.default
        if let bytes {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AtomicFileWriter.write(bytes, to: url)
        } else if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }
}
