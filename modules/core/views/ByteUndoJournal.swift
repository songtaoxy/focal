import Foundation

/// Immutable byte-level Undo/Redo journal scoped by file path and logical scope.
public struct ByteUndoJournal: Sendable, Equatable {
    public let maxCapacity: Int
    public let coalesceWindowSeconds: TimeInterval
    private let undoStack: [ByteUndoEntry]
    private let redoStack: [ByteUndoEntry]

    public init(
        maxCapacity: Int = 100,
        coalesceWindowSeconds: TimeInterval = 0.75,
        undoEntries: [ByteUndoEntry] = [],
        redoEntries: [ByteUndoEntry] = []
    ) {
        let boundedCapacity = max(1, maxCapacity)
        self.maxCapacity = boundedCapacity
        self.coalesceWindowSeconds = max(0, coalesceWindowSeconds)
        self.undoStack = Array(undoEntries.suffix(boundedCapacity))
        self.redoStack = Array(redoEntries.suffix(boundedCapacity))
    }

    public var undoEntries: [ByteUndoEntry] { undoStack }
    public var redoEntries: [ByteUndoEntry] { redoStack }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func canUndo(filePath: String? = nil, scope: String? = nil) -> Bool {
        lastMatchingIndex(in: undoStack, filePath: filePath, scope: scope) != nil
    }

    public func canRedo(filePath: String? = nil, scope: String? = nil) -> Bool {
        lastMatchingIndex(in: redoStack, filePath: filePath, scope: scope) != nil
    }

    public func undoEntries(filePath: String? = nil, scope: String? = nil) -> [ByteUndoEntry] {
        undoStack.filter { matches($0, filePath: filePath, scope: scope) }
    }

    public func redoEntries(filePath: String? = nil, scope: String? = nil) -> [ByteUndoEntry] {
        redoStack.filter { matches($0, filePath: filePath, scope: scope) }
    }

    /// Records an entry, coalescing rapid edits on the same `(filePath, scope, anchorSet)` and clearing redo.
    public func recording(_ entry: ByteUndoEntry, codec: FocalCodec = FocalCodec()) -> ByteUndoJournal {
        var nextUndo = undoStack
        if let last = nextUndo.last, shouldCoalesce(previous: last, next: entry) {
            let mergedSlices = mergeSlices(previous: last.lineSlices, next: entry.lineSlices)
            let mergedInverse = ByteUndoEntry.synthesizeInversePatches(from: mergedSlices, codec: codec)
            let merged = ByteUndoEntry(
                id: last.id,
                filePath: last.filePath,
                scope: last.scope,
                timestamp: entry.timestamp,
                patches: last.patches + entry.patches,
                inversePatches: mergedInverse,
                lineSlices: mergedSlices,
                label: entry.label.isEmpty ? last.label : entry.label
            )
            nextUndo[nextUndo.count - 1] = merged
        } else {
            nextUndo.append(entry)
            if nextUndo.count > maxCapacity {
                nextUndo.removeFirst(nextUndo.count - maxCapacity)
            }
        }
        return ByteUndoJournal(
            maxCapacity: maxCapacity,
            coalesceWindowSeconds: coalesceWindowSeconds,
            undoEntries: nextUndo,
            redoEntries: []
        )
    }

    /// Applies `patches` through `FocalCodec`, captures exact line byte slices, and records a new undo step.
    public func applyAndRecord(
        patches: [TaskLinePatch],
        to document: Data,
        filePath: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        label: String = "",
        codec: FocalCodec = FocalCodec()
    ) throws -> (updatedDocument: Data, entry: ByteUndoEntry, journal: ByteUndoJournal) {
        let updated = try codec.applyPatches(patches, to: document)
        var uniqueAnchors: [AnchorID] = []
        var seen = Set<AnchorID>()
        for patch in patches where seen.insert(patch.anchorID).inserted {
            uniqueAnchors.append(patch.anchorID)
        }
        let slices = try uniqueAnchors.map { anchorID in
            try ByteLineSlice.capture(anchorID: anchorID, beforeDocument: document, afterDocument: updated)
        }
        let inverse = ByteUndoEntry.synthesizeInversePatches(from: slices, codec: codec)
        let entry = ByteUndoEntry(
            filePath: filePath,
            scope: scope,
            timestamp: timestamp,
            patches: patches,
            inversePatches: inverse,
            lineSlices: slices,
            label: label
        )
        let nextJournal = recording(entry, codec: codec)
        return (updated, entry, nextJournal)
    }

    /// Pops the latest matching undo entry and moves it to the redo stack.
    public func undo(filePath: String? = nil, scope: String? = nil) -> (entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let idx = lastMatchingIndex(in: undoStack, filePath: filePath, scope: scope) else { return nil }
        var nextUndo = undoStack
        let entry = nextUndo.remove(at: idx)
        var nextRedo = redoStack
        nextRedo.append(entry)
        return (
            entry,
            ByteUndoJournal(
                maxCapacity: maxCapacity,
                coalesceWindowSeconds: coalesceWindowSeconds,
                undoEntries: nextUndo,
                redoEntries: nextRedo
            )
        )
    }

    /// Pops the latest matching redo entry and moves it back to the undo stack.
    public func redo(filePath: String? = nil, scope: String? = nil) -> (entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let idx = lastMatchingIndex(in: redoStack, filePath: filePath, scope: scope) else { return nil }
        var nextRedo = redoStack
        let entry = nextRedo.remove(at: idx)
        var nextUndo = undoStack
        nextUndo.append(entry)
        return (
            entry,
            ByteUndoJournal(
                maxCapacity: maxCapacity,
                coalesceWindowSeconds: coalesceWindowSeconds,
                undoEntries: nextUndo,
                redoEntries: nextRedo
            )
        )
    }

    /// Restores the document bytes for the latest matching undo entry with zero diff on untouched lines.
    public func applyUndo(
        to document: Data,
        filePath: String? = nil,
        scope: String? = nil
    ) throws -> (document: Data, entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let popped = undo(filePath: filePath, scope: scope) else { return nil }
        let restored = try Self.applySlices(popped.entry.lineSlices, to: document, useAfter: false)
        return (restored, popped.entry, popped.journal)
    }

    /// Reapplies the document bytes for the latest matching redo entry with zero diff on untouched lines.
    public func applyRedo(
        to document: Data,
        filePath: String? = nil,
        scope: String? = nil
    ) throws -> (document: Data, entry: ByteUndoEntry, journal: ByteUndoJournal)? {
        guard let popped = redo(filePath: filePath, scope: scope) else { return nil }
        let reapplied = try Self.applySlices(popped.entry.lineSlices, to: document, useAfter: true)
        return (reapplied, popped.entry, popped.journal)
    }

    /// Generates reverse `TaskLinePatch` commands corresponding to `entry`.
    public func generateInversePatches(for entry: ByteUndoEntry, codec: FocalCodec = FocalCodec()) -> [TaskLinePatch] {
        entry.makeReversePatches(codec: codec)
    }

    /// Applies line slices in descending order so untouched bytes and line endings remain verbatim.
    public static func applySlices(
        _ slices: [ByteLineSlice],
        to document: Data,
        useAfter: Bool
    ) throws -> Data {
        if slices.isEmpty { return document }

        var byAnchor: [AnchorID: Data] = [:]
        var targetIDs: [AnchorID] = []
        var targetBytes: [[UInt8]] = []
        for slice in slices {
            let payload = useAfter ? slice.afterBytes : slice.beforeBytes
            try AnchorRelocator.validateAnchorPreservation(
                anchorID: slice.anchorID,
                patchedLineBytes: Array(payload)
            )
            if byAnchor[slice.anchorID] == nil {
                targetIDs.append(slice.anchorID)
                targetBytes.append(Array(slice.anchorID.rawValue.utf8))
            }
            byAnchor[slice.anchorID] = payload
        }

        return try document.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }

            var matched: [(span: UTF8LineSpan, anchorID: AnchorID)] = []
            matched.reserveCapacity(targetIDs.count)
            var foundCount = 0

            UTF8LineScanner.scanLines(in: buffer) { span in
                guard foundCount < targetIDs.count,
                      let r = AnchorRelocator.extractTrailingAnchorRange(
                          in: buffer, start: span.contentStart, end: span.contentEnd
                      ) else { return }
                let idStart = r.tokenStart + 1
                for i in 0..<targetIDs.count {
                    if AnchorRelocator.matchesIDBytes(in: buffer, idStart: idStart, target: targetBytes[i]) {
                        matched.append((span, targetIDs[i]))
                        foundCount += 1
                        break
                    }
                }
            }

            if foundCount < targetIDs.count {
                let foundSet = Set(matched.map(\.anchorID))
                for id in targetIDs where !foundSet.contains(id) {
                    throw CodecError.anchorNotFound(id)
                }
            }

            var output = Data()
            output.reserveCapacity(buffer.count + matched.count * 16)
            var cursor = 0
            for item in matched {
                let span = item.span
                if cursor < span.contentStart {
                    output.append(buffer.baseAddress! + cursor, count: span.contentStart - cursor)
                }
                if let replacement = byAnchor[item.anchorID] {
                    output.append(replacement)
                }
                cursor = span.contentEnd
            }
            if cursor < buffer.count {
                output.append(buffer.baseAddress! + cursor, count: buffer.count - cursor)
            }
            return output
        }
    }

    private func shouldCoalesce(previous: ByteUndoEntry, next: ByteUndoEntry) -> Bool {
        guard coalesceWindowSeconds > 0 else { return false }
        let delta = next.timestamp - previous.timestamp
        guard delta >= 0 && delta <= coalesceWindowSeconds else { return false }
        return previous.filePath == next.filePath &&
               previous.scope == next.scope &&
               !previous.lineSlices.isEmpty &&
               previous.anchorIDs == next.anchorIDs
    }

    private func mergeSlices(previous: [ByteLineSlice], next: [ByteLineSlice]) -> [ByteLineSlice] {
        var nextByAnchor: [AnchorID: ByteLineSlice] = [:]
        for slice in next { nextByAnchor[slice.anchorID] = slice }
        return previous.map { prev in
            if let newer = nextByAnchor[prev.anchorID] {
                return prev.coalescing(with: newer)
            }
            return prev
        }
    }

    private func lastMatchingIndex(in stack: [ByteUndoEntry], filePath: String?, scope: String?) -> Int? {
        for index in stack.indices.reversed() {
            if matches(stack[index], filePath: filePath, scope: scope) {
                return index
            }
        }
        return nil
    }

    private func matches(_ entry: ByteUndoEntry, filePath: String?, scope: String?) -> Bool {
        if let filePath, entry.filePath != filePath { return false }
        if let scope, entry.scope != scope { return false }
        return true
    }
}
