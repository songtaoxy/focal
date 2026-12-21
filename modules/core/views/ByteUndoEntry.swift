import Foundation

/// Exact UTF-8 line content bytes (excluding line endings) captured before and after a mutation.
public struct ByteLineSlice: Sendable, Equatable, Hashable, Codable {
    public let anchorID: AnchorID
    public let lineNumber: Int
    public let contentStart: Int
    public let contentEnd: Int
    public let hasCRLF: Bool
    public let beforeBytes: Data
    public let afterBytes: Data

    public init(
        anchorID: AnchorID,
        lineNumber: Int,
        contentStart: Int,
        contentEnd: Int,
        hasCRLF: Bool,
        beforeBytes: Data,
        afterBytes: Data
    ) {
        self.anchorID = anchorID
        self.lineNumber = lineNumber
        self.contentStart = contentStart
        self.contentEnd = contentEnd
        self.hasCRLF = hasCRLF
        self.beforeBytes = beforeBytes
        self.afterBytes = afterBytes
    }

    public var byteRange: Range<Int> { contentStart..<contentEnd }

    /// Locates `anchorID` in both snapshots and captures its exact pre- and post-mutation line bytes.
    public static func capture(
        anchorID: AnchorID,
        beforeDocument: Data,
        afterDocument: Data
    ) throws -> ByteLineSlice {
        let before = try locateLine(anchorID: anchorID, in: beforeDocument)
        let after = try locateLine(anchorID: anchorID, in: afterDocument)
        try AnchorRelocator.validateAnchorPreservation(anchorID: anchorID, patchedLineBytes: Array(before.bytes))
        try AnchorRelocator.validateAnchorPreservation(anchorID: anchorID, patchedLineBytes: Array(after.bytes))
        return ByteLineSlice(
            anchorID: anchorID,
            lineNumber: before.span.lineNumber,
            contentStart: before.span.contentStart,
            contentEnd: before.span.contentEnd,
            hasCRLF: before.span.hasCRLF,
            beforeBytes: before.bytes,
            afterBytes: after.bytes
        )
    }

    /// Returns a slice preserving the original `beforeBytes` while advancing `afterBytes` during coalescing.
    public func coalescing(with newer: ByteLineSlice) -> ByteLineSlice {
        ByteLineSlice(
            anchorID: anchorID,
            lineNumber: lineNumber,
            contentStart: contentStart,
            contentEnd: contentEnd,
            hasCRLF: hasCRLF,
            beforeBytes: beforeBytes,
            afterBytes: newer.afterBytes
        )
    }

    /// Returns a copy with `beforeBytes` and `afterBytes` swapped.
    public func inverted() -> ByteLineSlice {
        ByteLineSlice(
            anchorID: anchorID,
            lineNumber: lineNumber,
            contentStart: contentStart,
            contentEnd: contentEnd,
            hasCRLF: hasCRLF,
            beforeBytes: afterBytes,
            afterBytes: beforeBytes
        )
    }

    static func locateLine(
        anchorID: AnchorID,
        in document: Data
    ) throws -> (span: UTF8LineSpan, bytes: Data) {
        let targetBytes = Array(anchorID.rawValue.utf8)
        return try document.withUnsafeBytes { raw in
            let buffer = raw.bindMemory(to: UInt8.self)
            guard UTF8LineScanner.isValidUTF8(buffer) else { throw CodecError.invalidUTF8 }
            var foundSpan: UTF8LineSpan?
            UTF8LineScanner.scanLines(in: buffer) { span in
                guard foundSpan == nil,
                      let r = AnchorRelocator.extractTrailingAnchorRange(
                          in: buffer, start: span.contentStart, end: span.contentEnd
                      ),
                      AnchorRelocator.matchesIDBytes(in: buffer, idStart: r.tokenStart + 1, target: targetBytes) else {
                    return
                }
                foundSpan = span
            }
            guard let span = foundSpan, let base = buffer.baseAddress else {
                throw CodecError.anchorNotFound(anchorID)
            }
            let bytes = Data(bytes: base + span.contentStart, count: span.contentLength)
            return (span, bytes)
        }
    }
}

/// Immutable undo/redo step pairing line-level byte slices with forward and reverse `TaskLinePatch` records.
public struct ByteUndoEntry: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let filePath: String
    public let scope: String
    public let timestamp: TimeInterval
    public let patches: [TaskLinePatch]
    public let inversePatches: [TaskLinePatch]
    public let lineSlices: [ByteLineSlice]
    public let label: String
    public let documentMutation: ByteDocumentMutation?

    public init(
        id: UUID = UUID(),
        filePath: String,
        scope: String = "default",
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        patches: [TaskLinePatch],
        inversePatches: [TaskLinePatch] = [],
        lineSlices: [ByteLineSlice],
        label: String = "",
        documentMutation: ByteDocumentMutation? = nil
    ) {
        self.id = id
        self.filePath = filePath
        self.scope = scope
        self.timestamp = timestamp
        self.patches = patches
        self.inversePatches = inversePatches
        self.lineSlices = lineSlices
        self.label = label
        self.documentMutation = documentMutation
    }

    public var anchorIDs: Set<AnchorID> {
        Set(lineSlices.map(\.anchorID))
    }

    /// Synthesizes semantic reverse `TaskLinePatch` values from line slices when not explicitly stored.
    public func makeReversePatches(codec: FocalCodec = FocalCodec()) -> [TaskLinePatch] {
        if !inversePatches.isEmpty { return inversePatches }
        return Self.synthesizeInversePatches(from: lineSlices, codec: codec)
    }

    /// Computes minimal semantic reverse `TaskLinePatch` values comparing `beforeBytes` against `afterBytes`.
    public static func synthesizeInversePatches(
        from slices: [ByteLineSlice],
        codec: FocalCodec = FocalCodec()
    ) -> [TaskLinePatch] {
        var result: [TaskLinePatch] = []
        result.reserveCapacity(slices.count)

        for slice in slices {
            guard let beforeDoc = try? codec.parseDocument(utf8: slice.beforeBytes, projectPath: ""),
                  let afterDoc = try? codec.parseDocument(utf8: slice.afterBytes, projectPath: ""),
                  let beforeTask = beforeDoc.tasks.first(where: { $0.anchorID == slice.anchorID }),
                  let afterTask = afterDoc.tasks.first(where: { $0.anchorID == slice.anchorID }) else {
                continue
            }

            let newStatus = beforeTask.status != afterTask.status ? beforeTask.status : nil
            let newTitle = beforeTask.title != afterTask.title ? beforeTask.title : nil

            let clearPriority = beforeTask.meta.priority == nil && afterTask.meta.priority != nil
            let newPriority = (!clearPriority && beforeTask.meta.priority != afterTask.meta.priority)
                ? beforeTask.meta.priority : nil

            let clearDue = beforeTask.meta.due == nil && afterTask.meta.due != nil
            let newDue = (!clearDue && beforeTask.meta.due != afterTask.meta.due)
                ? beforeTask.meta.due : nil

            let newActual = beforeTask.meta.actualMinutes != afterTask.meta.actualMinutes
                ? beforeTask.meta.actualMinutes : nil

            var customUpdates: [String: String?] = [:]
            let allKeys = Set(beforeTask.meta.customColumns.keys).union(afterTask.meta.customColumns.keys)
            for key in allKeys {
                let bVal = beforeTask.meta.customColumns[key]
                let aVal = afterTask.meta.customColumns[key]
                if bVal != aVal {
                    customUpdates[key] = bVal
                }
            }

            result.append(TaskLinePatch(
                anchorID: slice.anchorID,
                newStatus: newStatus,
                newTitle: newTitle,
                newPriority: newPriority,
                clearPriority: clearPriority,
                newDue: newDue,
                clearDue: clearDue,
                newDone: nil,
                newActualMinutes: newActual,
                customColumnUpdates: customUpdates
            ))
        }
        return result
    }
}
