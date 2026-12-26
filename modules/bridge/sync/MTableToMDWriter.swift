import Foundation
import MTableKernel

/// Outcome of projecting an `.mtable` row's structured changes back to its `.md` YAML header.
public enum MTableToMDWriteResult: Sendable, Equatable {
    case written(rowID: RowID, relPath: String, yamlSHA256: String)
    case unchanged(rowID: RowID, relPath: String)
    case skippedNoSourceFile(rowID: RowID)
    case deferredICloudPlaceholder(rowID: RowID, expectedPath: String)
    case deferredMissingFile(rowID: RowID, expectedPath: String)
}

/// Scenario 2 writer: patches only the top YAML frontmatter range while keeping body SHA-256 and unknown keys verbatim.
public enum MTableToMDWriter {
    public static func writeRow(
        rowID: RowID,
        rawCells: [ColumnID: String?],
        revision: UInt64,
        vaultRootURL: URL,
        watermarks: VaultSyncWatermarkStore,
        idIndex: FocalIDPrefixIndex? = nil,
        updatedKeys: Set<String>? = nil,
        fileManager: FileManager = .default
    ) throws -> MTableToMDWriteResult {
        let rawSource = (rawCells[FocalMTableColumns.sourceMD] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Headless lightweight todo: no backing `.md` file; never fabricate an empty file.
        guard !rawSource.isEmpty else {
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: false, relPath: "")
            return .skippedNoSourceFile(rowID: rowID)
        }

        let resolution = FocalPathResolver.resolve(
            rawSource,
            recordID: (rawCells[FocalMTableColumns.uid] ?? nil) ?? rowID.rawValue,
            vaultRootURL: vaultRootURL,
            idIndex: idIndex,
            fileManager: fileManager,
            triggerICloudDownload: false
        )

        switch resolution {
        case .empty:
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: false, relPath: "")
            return .skippedNoSourceFile(rowID: rowID)
        case .icloudDownloading(let expectedURL, _):
            let rel = MDToMTableIngestor.relativePath(of: expectedURL, vaultRootURL: vaultRootURL)
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: true, relPath: rel)
            return .deferredICloudPlaceholder(rowID: rowID, expectedPath: rel)
        case .missing(let expectedURL):
            let rel = MDToMTableIngestor.relativePath(of: expectedURL, vaultRootURL: vaultRootURL)
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: true, relPath: rel)
            return .deferredMissingFile(rowID: rowID, expectedPath: rel)
        case .rejectedPathEscape(let raw):
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: true, relPath: raw)
            return .deferredMissingFile(rowID: rowID, expectedPath: raw)
        case .resolved(let fileURL, _, _):
            let relPath = MDToMTableIngestor.relativePath(of: fileURL, vaultRootURL: vaultRootURL)
            do {
                return try patchFileHeader(
                    fileURL: fileURL, relPath: relPath, rowID: rowID,
                    rawCells: rawCells, revision: revision, watermarks: watermarks,
                    updatedKeys: updatedKeys
                )
            } catch {
                // Rollback safety: freeze external write on failure and keep row queued in `dirty_to_md`.
                try? watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: true, relPath: relPath)
                throw error
            }
        }
    }

    private static func patchFileHeader(
        fileURL: URL,
        relPath: String,
        rowID: RowID,
        rawCells: [ColumnID: String?],
        revision: UInt64,
        watermarks: VaultSyncWatermarkStore,
        updatedKeys: Set<String>?
    ) throws -> MTableToMDWriteResult {
        let originalData = try Data(contentsOf: fileURL)
        guard let block = MDToMTableIngestor.splitFrontmatterBytes(originalData),
              let headerText = String(data: block.headerBytes, encoding: .utf8) else {
            try watermarks.markDirtyToMD(rowID: rowID.rawValue, revision: revision, dirty: true, relPath: relPath)
            return .deferredMissingFile(rowID: rowID, expectedPath: relPath)
        }

        let mappedYAML = FocalYAMLRowMapper.rowToYAML(FocalMappedRow(rowID: rowID, rawCells: rawCells))
        let patchedHeaderBytes = patchHeaderLines(
            headerText: headerText,
            mappedYAML: mappedYAML,
            targetKeys: updatedKeys
        )
        let newSHA = VaultSyncWatermarkStore.sha256Hex(of: patchedHeaderBytes)

        if patchedHeaderBytes == block.headerBytes {
            let meta = VaultSyncWatermarkStore.fileMetadata(at: fileURL)
            try watermarks.upsert(VaultSyncWatermarkRecord(
                rowID: rowID.rawValue, relPath: relPath, lastYAMLSHA256: newSHA,
                lastMTableRev: revision, lastMDMtimeNS: meta?.mtimeNS ?? 0,
                lastMDInode: meta?.inode ?? 0, dirtyToMD: false
            ))
            return .unchanged(rowID: rowID, relPath: relPath)
        }

        var nextData = Data()
        nextData.reserveCapacity(block.bomBytes.count + patchedHeaderBytes.count + block.tailBytes.count)
        nextData.append(block.bomBytes)
        nextData.append(patchedHeaderBytes)
        nextData.append(block.tailBytes) // Exact body bytes preserved verbatim (SHA-256 unchanged).

        try nextData.write(to: fileURL, options: .atomic)
        let meta = VaultSyncWatermarkStore.fileMetadata(at: fileURL)
        try watermarks.upsert(VaultSyncWatermarkRecord(
            rowID: rowID.rawValue, relPath: relPath, lastYAMLSHA256: newSHA,
            lastMTableRev: revision, lastMDMtimeNS: meta?.mtimeNS ?? 0,
            lastMDInode: meta?.inode ?? 0, dirtyToMD: false
        ))
        return .written(rowID: rowID, relPath: relPath, yamlSHA256: newSHA)
    }

    static func patchHeaderLines(
        headerText: String,
        mappedYAML: [String: String],
        targetKeys: Set<String>?
    ) -> Data {
        let eol = headerText.contains("\r\n") ? "\r\n" : "\n"
        var rawLines = headerText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        let hasTrailingNewline = rawLines.last == ""
        if hasTrailingNewline { rawLines.removeLast() }
        guard rawLines.count >= 2,
              rawLines[0].trimmingCharacters(in: .whitespaces) == "---" else {
            return Data(headerText.utf8)
        }
        let closeLine = rawLines.removeLast()
        var lines = Array(rawLines.dropFirst())
        let allowedKeys = targetKeys ?? Set(mappedYAML.keys)
        var seen = Set<String>()

        for i in lines.indices {
            let line = lines[i]
            if line.hasPrefix(" ") || line.hasPrefix("\t") || line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard allowedKeys.contains(key) else { continue }
            seen.insert(key)
            if let nextVal = mappedYAML[key] {
                lines[i] = "\(key): \(formatYAMLValue(nextVal))"
            }
        }

        // Append newly set mapped keys inside frontmatter without disturbing unknown keys.
        let missingKeys = allowedKeys.subtracting(seen).sorted()
        for key in missingKeys {
            guard key != "col_source_md", key != "source_md", let nextVal = mappedYAML[key] else { continue }
            lines.append("\(key): \(formatYAMLValue(nextVal))")
        }

        let joined = (["---"] + lines + [closeLine]).joined(separator: eol) + (hasTrailingNewline ? eol : "")
        return Data(joined.utf8)
    }

    private static func formatYAMLValue(_ value: String) -> String {
        if value.isEmpty { return "\"\"" }
        let needsQuote = value.contains(":") || value.contains("#") || value.contains("\"")
            || value.contains("[") || value.contains("]") || value.contains(",")
            || value.hasPrefix(" ") || value.hasSuffix(" ") || value.hasPrefix("-")
            || value.hasPrefix("'") || value.hasPrefix("{") || value.hasPrefix("*")
            || value.hasPrefix("&") || value.hasPrefix("!")
        guard needsQuote else { return value }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
