import Foundation

/// Errors emitted by the isolated file-bus sync layer (`modules/core/sync/`).
public enum SyncBusError: Error, Sendable, Equatable {
    case privacyCircuitBreakerTripped(AnchorID)
    case corruptedEnvelope(source: String, reason: String)
    case invalidWALLine(line: Int, reason: String)
    case invalidManifest(reason: String)
    case pathTraversalDetected(String)
    case forbiddenMirrorEntry(String)
    case invalidHLCTimestamp(String)
    case ioFailure(String)
}

/// Atomic file writer using same-directory temp file, fsync, and POSIX `rename(2)`.
public enum AtomicFileWriter {
    public static func write(_ data: Data, to destination: URL, fileManager: FileManager = .default) throws {
        let directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let tempName = ".tmp-\(UUID().uuidString)-\(destination.lastPathComponent)"
        let tempURL = directory.appendingPathComponent(tempName)

        do {
            let created = fileManager.createFile(atPath: tempURL.path, contents: nil, attributes: nil)
            guard created else {
                throw SyncBusError.ioFailure("Failed to create temp file: \(tempURL.lastPathComponent)")
            }

            let handle = try FileHandle(forWritingTo: tempURL)
            do {
                try handle.write(contentsOf: data)
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }

            let rc = tempURL.path.withCString { src in
                destination.path.withCString { dst in
                    rename(src, dst)
                }
            }
            if rc != 0 {
                let code = errno
                throw SyncBusError.ioFailure("Atomic rename failed with errno \(code)")
            }
        } catch {
            try? fileManager.removeItem(at: tempURL)
            if let busError = error as? SyncBusError {
                throw busError
            }
            throw SyncBusError.ioFailure(error.localizedDescription)
        }
    }

    /// Reads existing file bytes (if any), appends `lineData` with trailing LF, and commits atomically.
    public static func appendLineAtomic(
        _ lineData: Data,
        to destination: URL,
        fileManager: FileManager = .default
    ) throws {
        var combined = (try? Data(contentsOf: destination)) ?? Data()
        if !combined.isEmpty && combined.last != 0x0A {
            combined.append(0x0A)
        }
        combined.append(lineData)
        if lineData.last != 0x0A {
            combined.append(0x0A)
        }
        try write(combined, to: destination, fileManager: fileManager)
    }

    /// Returns a validated single-segment path component safe for file naming.
    public static func sanitizeFileComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var result = ""
        result.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                result.append("_")
            }
        }
        return result.isEmpty ? "item" : result
    }

    /// Rejects absolute paths and parent directory traversal segments.
    public static func validateRelativePath(_ relativePath: String) throws -> String {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\0") else {
            throw SyncBusError.pathTraversalDetected(relativePath)
        }
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." {
                throw SyncBusError.pathTraversalDetected(relativePath)
            }
        }
        return relativePath
    }
}
