import Darwin
import Foundation

public enum ClipVaultWriterError: Error, LocalizedError, Equatable, Sendable {
    case missingRootPath
    case missingFilename
    case invalidFilename(String)
    case pathOutOfBounds(String)
    case directoryCreationFailed(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingRootPath:
            return "未配置摘录保存目录"
        case .missingFilename:
            return "缺少摘录文件名"
        case .invalidFilename(let name):
            return "摘录文件名包含非法字符：\(name)"
        case .pathOutOfBounds(let detail):
            return "目标路径越界：\(detail)"
        case .directoryCreationFailed(let detail):
            return "创建 iCloud 摘录目录失败：\(detail)"
        case .writeFailed(let detail):
            return "写入 Markdown 文件失败：\(detail)"
        }
    }
}

/// Collision-free POSIX `O_CREAT | O_EXCL` + `NSFileCoordinator` Markdown writer for iCloud Drive & local vaults.
public enum ClipAtomicVaultWriter: Sendable {
    public static func validateFilename(_ rawFilename: String) throws -> String {
        let trimmed = rawFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClipVaultWriterError.missingFilename }
        if trimmed == "." || trimmed == ".."
            || trimmed.contains("/") || trimmed.contains("\\")
            || trimmed.contains("\0") {
            throw ClipVaultWriterError.invalidFilename(trimmed)
        }
        return trimmed
    }

    public static func validateSubDirSegments(_ segments: [String]) throws -> [String] {
        var cleaned: [String] = []
        for seg in segments {
            let s = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            if s == "." || s == ".." || s.contains("/") || s.contains("\\") || s.contains("\0") {
                throw ClipVaultWriterError.pathOutOfBounds(s)
            }
            cleaned.append(s)
        }
        return cleaned
    }

    public static func splitFilename(_ filename: String) -> (stem: String, ext: String) {
        guard let dotIdx = filename.lastIndex(of: "."), dotIdx > filename.startIndex else {
            return (filename, "")
        }
        return (String(filename[..<dotIdx]), String(filename[dotIdx...]))
    }

    /// Previews the next non-colliding target path (`foo.md`, `foo-2.md`...) without touching disk.
    public static func previewTargetPath(
        rootURL: URL,
        subDirSegments: [String],
        filename: String
    ) -> String {
        var dirURL = rootURL
        for seg in subDirSegments where !seg.isEmpty && seg != "." && seg != ".." {
            dirURL.appendPathComponent(seg, isDirectory: true)
        }
        let safeName = (try? validateFilename(filename)) ?? "clip.md"
        let (stem, ext) = splitFilename(safeName)
        let fm = FileManager.default
        for attempt in 1..<100 {
            let candidate = attempt == 1 ? safeName : "\(stem)-\(attempt)\(ext)"
            let path = dirURL.appendingPathComponent(candidate, isDirectory: false).path
            if !fm.fileExists(atPath: path) { return path }
        }
        return dirURL.appendingPathComponent(safeName, isDirectory: false).path
    }

    /// Atomically writes Markdown content using `O_CREAT | O_EXCL` (retrying `-2`, `-3` on `EEXIST`),
    /// wrapped in `NSFileCoordinator` when `coordinateForICloud` is enabled.
    public static func saveMarkdown(
        rootURL: URL,
        subDirSegments: [String],
        filename: String,
        content: String,
        coordinateForICloud: Bool = false
    ) throws -> (finalFilename: String, relativePath: String, fullPath: String) {
        let rawRoot = rootURL.path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawRoot.isEmpty else { throw ClipVaultWriterError.missingRootPath }

        let safeFilename = try validateFilename(filename)
        let cleanSegments = try validateSubDirSegments(subDirSegments)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        } catch {
            throw ClipVaultWriterError.directoryCreationFailed(error.localizedDescription)
        }

        let realRootURL = rootURL.resolvingSymlinksInPath()
        var targetDirURL = realRootURL
        for seg in cleanSegments {
            targetDirURL.appendPathComponent(seg, isDirectory: true)
        }
        do {
            try fm.createDirectory(at: targetDirURL, withIntermediateDirectories: true)
        } catch {
            throw ClipVaultWriterError.directoryCreationFailed(error.localizedDescription)
        }

        let realTargetDirURL = targetDirURL.resolvingSymlinksInPath()
        guard isWithinRoot(realRootURL.path, targetPath: realTargetDirURL.path) else {
            throw ClipVaultWriterError.pathOutOfBounds(realTargetDirURL.path)
        }

        let (stem, ext) = splitFilename(safeFilename)
        let utf8Bytes = Array(content.utf8)

        for attempt in 1...10_000 {
            let candidateName: String
            if attempt == 1 {
                candidateName = safeFilename
            } else if attempt < 10_000 {
                candidateName = "\(stem)-\(attempt)\(ext)"
            } else {
                candidateName = "\(stem)-\(Int(Date().timeIntervalSince1970 * 1000))\(ext)"
            }
            let candidateURL = realTargetDirURL.appendingPathComponent(candidateName, isDirectory: false)
            guard isWithinRoot(realRootURL.path, targetPath: candidateURL.path) else {
                throw ClipVaultWriterError.pathOutOfBounds(candidateURL.path)
            }

            if try tryWriteExclusive(
                bytes: utf8Bytes,
                to: candidateURL,
                coordinate: coordinateForICloud
            ) {
                let relativePath = cleanSegments.isEmpty
                    ? candidateName
                    : "\(cleanSegments.joined(separator: "/"))/\(candidateName)"
                return (candidateName, relativePath, candidateURL.path)
            }
        }
        throw ClipVaultWriterError.writeFailed("无法生成不冲突的文件名")
    }

    /// Builds a `[normalizedBodyHash: ClipDedupEntry]` map from existing `.md` files in the target directory
    /// so clips created on macOS `desktop-clip-md` in iCloud are recognized as duplicates on iPhone.
    public static func buildDirectoryBodyHashIndex(
        rootURL: URL,
        subDirSegments: [String],
        maxFiles: Int = 500
    ) -> [String: ClipDedupEntry] {
        guard let cleanSegments = try? validateSubDirSegments(subDirSegments) else { return [:] }
        var dirURL = rootURL
        for seg in cleanSegments { dirURL.appendPathComponent(seg, isDirectory: true) }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else { return [:] }

        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        let candidates: [(url: URL, modDate: Date)] = urls.compactMap { url in
            guard url.pathExtension.lowercased() == "md",
                  let vals = try? url.resourceValues(forKeys: Set(keys)),
                  vals.isRegularFile == true,
                  (vals.fileSize ?? 0) <= 2_000_000 else { return nil }
            return (url, vals.contentModificationDate ?? .distantPast)
        }.sorted { $0.modDate > $1.modDate }

        var index: [String: ClipDedupEntry] = [:]
        for item in candidates.prefix(maxFiles) {
            guard let doc = try? String(contentsOf: item.url, encoding: .utf8) else { continue }
            let hash = ClipDeduplicator.computeNormalizedBodyHash(fromDocument: doc)
            guard !hash.isEmpty, index[hash] == nil else { continue }
            let name = item.url.lastPathComponent
            let rel = cleanSegments.isEmpty ? name : "\(cleanSegments.joined(separator: "/"))/\(name)"
            let iso = ClipMarkdownBuilder.formatTimestampParts(item.modDate).isoLocal
            index[hash] = ClipDedupEntry(
                fingerprint: "",
                savedAtIso: iso,
                relativePath: rel,
                fullPath: item.url.resolvingSymlinksInPath().path,
                title: extractFrontmatterTitle(doc) ?? name,
                contentHash: hash
            )
        }
        return index
    }

    private static func tryWriteExclusive(bytes: [UInt8], to url: URL, coordinate: Bool) throws -> Bool {
        if !coordinate {
            return try writePOSIXExclusive(bytes: bytes, path: url.path)
        }
        var coordError: NSError?
        var blockExecuted = false
        var innerResult: Result<Bool, Error> = .success(false)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: [], error: &coordError) { coordinatedURL in
            blockExecuted = true
            innerResult = Result { try writePOSIXExclusive(bytes: bytes, path: coordinatedURL.path) }
        }
        if blockExecuted {
            return try innerResult.get()
        }
        // Fallback when filecoordinationd XPC is unavailable (e.g., headless CI/CLI test sandboxes).
        return try writePOSIXExclusive(bytes: bytes, path: url.path)
    }

    private static func writePOSIXExclusive(bytes: [UInt8], path: String) throws -> Bool {
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        if fd == -1 {
            if errno == EEXIST { return false }
            throw ClipVaultWriterError.writeFailed(String(cString: strerror(errno)))
        }
        defer { Darwin.close(fd) }
        var written = 0
        try bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            while written < bytes.count {
                let n = Darwin.write(fd, base.advanced(by: written), bytes.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw ClipVaultWriterError.writeFailed(String(cString: strerror(errno)))
                }
                written += n
            }
        }
        return true
    }

    private static func extractFrontmatterTitle(_ doc: String) -> String? {
        let lines = doc.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              lines.count > 1,
              let close = lines[1...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return nil
        }
        for line in lines[1..<close] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("title:") {
                var val = trimmed.dropFirst("title:".count).trimmingCharacters(in: .whitespaces)
                if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")), val.count >= 2 {
                    val.removeFirst(); val.removeLast()
                }
                if !val.isEmpty { return val }
            }
        }
        return nil
    }

    private static func isWithinRoot(_ rootPath: String, targetPath: String) -> Bool {
        if targetPath == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return targetPath.hasPrefix(prefix)
    }
}
