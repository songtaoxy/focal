import Foundation

/// Recursive scanner and atomic archive/restore/trash manager for the iCloud Clip Vault.
public enum ClipVaultBrowser: Sendable {
    public static let archiveDirectoryName = "archive"

    /// Recursively scans `rootURL` for `.md` clips (skipping hidden files/folders).
    public static func scan(
        rootURL: URL,
        coordinateForICloud: Bool = false
    ) -> ClipVaultSnapshot {
        let fm = FileManager.default
        let realRoot = rootURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: realRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return .empty(rootPath: rootURL.path)
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: realRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return .empty(rootPath: rootURL.path)
        }

        let rootPrefix = realRoot.path.hasSuffix("/") ? realRoot.path : realRoot.path + "/"
        var items: [ClipVaultItem] = []

        while let entryURL = enumerator.nextObject() as? URL {
            let name = entryURL.lastPathComponent
            if name.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? entryURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  entryURL.pathExtension.lowercased() == "md" else {
                continue
            }
            let realEntry = entryURL.resolvingSymlinksInPath()
            guard realEntry.path.hasPrefix(rootPrefix) else { continue }
            let relativePath = String(realEntry.path.dropFirst(rootPrefix.count))
            guard !relativePath.isEmpty,
                  let content = readString(at: realEntry, coordinate: coordinateForICloud) else {
                continue
            }
            let modDate = values.contentModificationDate ?? Date.distantPast
            items.append(
                ClipMarkdownParser.parse(
                    markdown: content,
                    relativePath: relativePath,
                    fullPath: realEntry.path,
                    modifiedAt: modDate
                )
            )
        }

        items.sort { lhs, rhs in
            if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
            return lhs.relativePath < rhs.relativePath
        }
        let archivedCount = items.reduce(0) { $0 + ($1.isArchived ? 1 : 0) }
        return ClipVaultSnapshot(
            rootPath: realRoot.path,
            items: items,
            pendingCount: items.count - archivedCount,
            archivedCount: archivedCount
        )
    }

    /// Reads the raw UTF-8 Markdown content of a validated relative clip path.
    public static func readRawMarkdown(
        rootURL: URL,
        relativePath: String,
        coordinateForICloud: Bool = false
    ) throws -> String {
        let (_, sourceURL) = try resolveContainedURL(rootURL: rootURL, relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw ClipVaultBrowseError.fileNotFound(relativePath)
        }
        guard let text = readString(at: sourceURL, coordinate: coordinateForICloud) else {
            throw ClipVaultBrowseError.fileNotFound(relativePath)
        }
        return text
    }

    /// Moves a clip into `archive/YYYY-MM/` with collision-free filename resolution.
    @discardableResult
    public static func archiveClip(
        rootURL: URL,
        relativePath: String,
        date: Date = Date(),
        coordinateForICloud: Bool = false
    ) throws -> String {
        let (realRoot, sourceURL) = try resolveContainedURL(rootURL: rootURL, relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw ClipVaultBrowseError.fileNotFound(relativePath)
        }
        if relativePath.hasPrefix("\(archiveDirectoryName)/") {
            return relativePath
        }

        let parts = ClipMarkdownBuilder.formatTimestampParts(date)
        let targetDir = realRoot
            .appendingPathComponent(archiveDirectoryName, isDirectory: true)
            .appendingPathComponent("\(parts.year)-\(parts.month)", isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let destinationURL = uniqueDestinationURL(in: targetDir, filename: sourceURL.lastPathComponent)
        try moveFile(from: sourceURL, to: destinationURL, coordinate: coordinateForICloud)
        return "\(archiveDirectoryName)/\(parts.year)-\(parts.month)/\(destinationURL.lastPathComponent)"
    }

    /// Restores an archived clip back to the vault root directory with collision-free naming.
    @discardableResult
    public static func restoreClip(
        rootURL: URL,
        relativePath: String,
        coordinateForICloud: Bool = false
    ) throws -> String {
        let (realRoot, sourceURL) = try resolveContainedURL(rootURL: rootURL, relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw ClipVaultBrowseError.fileNotFound(relativePath)
        }
        guard relativePath.hasPrefix("\(archiveDirectoryName)/") else {
            return relativePath
        }

        let destinationURL = uniqueDestinationURL(in: realRoot, filename: sourceURL.lastPathComponent)
        try moveFile(from: sourceURL, to: destinationURL, coordinate: coordinateForICloud)
        return destinationURL.lastPathComponent
    }

    /// Moves a clip inside the vault to the system Trash.
    public static func trashClip(
        rootURL: URL,
        relativePath: String,
        coordinateForICloud: Bool = false
    ) throws {
        let (_, sourceURL) = try resolveContainedURL(rootURL: rootURL, relativePath: relativePath)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw ClipVaultBrowseError.fileNotFound(relativePath)
        }
        do {
            try trashFile(at: sourceURL, coordinate: coordinateForICloud)
        } catch {
            throw ClipVaultBrowseError.trashFailed(error.localizedDescription)
        }
    }

    private static func resolveContainedURL(rootURL: URL, relativePath: String) throws -> (URL, URL) {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.contains("\\"), !trimmed.contains("\0") else {
            throw ClipVaultBrowseError.invalidRelativePath(relativePath)
        }
        let segments = trimmed.split(separator: "/").map(String.init)
        guard !segments.isEmpty, !segments.contains("."), !segments.contains("..") else {
            throw ClipVaultBrowseError.invalidRelativePath(relativePath)
        }
        let realRoot = rootURL.resolvingSymlinksInPath()
        var candidate = realRoot
        for seg in segments { candidate.appendPathComponent(seg, isDirectory: false) }
        let realCandidate = candidate.resolvingSymlinksInPath()
        let prefix = realRoot.path.hasSuffix("/") ? realRoot.path : realRoot.path + "/"
        guard realCandidate.path.hasPrefix(prefix) else {
            throw ClipVaultBrowseError.invalidRelativePath(relativePath)
        }
        return (realRoot, realCandidate)
    }

    private static func uniqueDestinationURL(in dirURL: URL, filename: String) -> URL {
        let fm = FileManager.default
        let (stem, ext) = ClipAtomicVaultWriter.splitFilename(filename)
        for attempt in 1...1000 {
            let name = attempt == 1 ? filename : "\(stem)-\(attempt)\(ext)"
            let url = dirURL.appendingPathComponent(name, isDirectory: false)
            if !fm.fileExists(atPath: url.path) { return url }
        }
        return dirURL.appendingPathComponent("\(stem)-\(Int(Date().timeIntervalSince1970))\(ext)", isDirectory: false)
    }

    private static func readString(at url: URL, coordinate: Bool) -> String? {
        if !coordinate {
            return try? String(contentsOf: url, encoding: .utf8)
        }
        var result: String?
        var coordErr: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { readURL in
            result = try? String(contentsOf: readURL, encoding: .utf8)
        }
        return result
    }

    private static func moveFile(from source: URL, to destination: URL, coordinate: Bool) throws {
        do {
            if !coordinate {
                try FileManager.default.moveItem(at: source, to: destination)
                return
            }
            var coordErr: NSError?
            var opErr: Error?
            NSFileCoordinator().coordinate(
                writingItemAt: source, options: .forMoving,
                writingItemAt: destination, options: .forReplacing,
                error: &coordErr
            ) { coordSrc, coordDst in
                do { try FileManager.default.moveItem(at: coordSrc, to: coordDst) }
                catch { opErr = error }
            }
            if let error = opErr ?? coordErr { throw error }
        } catch {
            throw ClipVaultBrowseError.moveFailed(error.localizedDescription)
        }
    }

    private static func trashFile(at url: URL, coordinate: Bool) throws {
        if !coordinate {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return
        }
        var coordErr: NSError?
        var opErr: Error?
        NSFileCoordinator().coordinate(
            writingItemAt: url, options: .forDeleting,
            error: &coordErr
        ) { coordURL in
            do { try FileManager.default.trashItem(at: coordURL, resultingItemURL: nil) }
            catch { opErr = error }
        }
        if let error = opErr ?? coordErr { throw error }
    }
}
