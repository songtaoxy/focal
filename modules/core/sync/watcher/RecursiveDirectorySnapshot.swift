import Foundation

/// Recursive snapshot of non-ignored files and subdirectories inside a watched workspace root.
public struct RecursiveDirectorySnapshot: Sendable, Equatable {
    /// Metadata and sync directories excluded from recursive watching and diffing.
    public static let defaultIgnoredDirectories: Set<String> = [
        ".git",
        ".worktrees",
        ".focal",
        "_ops_wal",
    ]

    /// Relative file paths (normalized with `/`) mapped to metadata fingerprints.
    public let entries: [String: FileFingerprint]

    /// Normalized relative directory paths discovered under the root (`""` represents the root itself).
    public let directories: Set<String>

    public init(
        entries: [String: FileFingerprint] = [:],
        directories: Set<String> = [""]
    ) {
        self.entries = entries
        self.directories = directories.isEmpty ? [""] : directories
    }

    /// Returns sorted relative file paths added, modified, or deleted since `previous`.
    public func changedPaths(from previous: RecursiveDirectorySnapshot) -> [String] {
        var changed: Set<String> = []
        for (path, fp) in entries where previous.entries[path] != fp {
            changed.insert(path)
        }
        for path in previous.entries.keys where entries[path] == nil {
            changed.insert(path)
        }
        return changed.sorted()
    }

    /// Returns sorted relative directory paths newly present compared to `previous`.
    public func addedDirectories(from previous: RecursiveDirectorySnapshot) -> [String] {
        directories.subtracting(previous.directories).sorted()
    }

    /// Returns sorted relative directory paths no longer present compared to `previous`.
    public func removedDirectories(from previous: RecursiveDirectorySnapshot) -> [String] {
        previous.directories.subtracting(directories).sorted()
    }

    /// Returns whether a single path component should be excluded from snapshots and watching.
    public static func shouldIgnore(
        component: String,
        ignoredDirectoryNames: Set<String> = defaultIgnoredDirectories
    ) -> Bool {
        if component.isEmpty || component.hasPrefix(".") || component.hasPrefix(".tmp-") {
            return true
        }
        return ignoredDirectoryNames.contains(component)
    }

    /// Synchronously captures a recursive snapshot excluding hidden files and ignored directories.
    public static func capture(
        directoryURL: URL,
        ignoredDirectoryNames: Set<String> = defaultIgnoredDirectories,
        fileManager: FileManager = .default
    ) -> RecursiveDirectorySnapshot {
        let resolvedRoot = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        guard fileManager.fileExists(atPath: resolvedRoot.path) else {
            return RecursiveDirectorySnapshot()
        }
        let rootPrefix = resolvedRoot.path.hasSuffix("/")
            ? resolvedRoot.path
            : resolvedRoot.path + "/"

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isRegularFileKey,
            .fileSizeKey,
            .contentModificationDateKey,
        ]
        guard let enumerator = fileManager.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return RecursiveDirectorySnapshot()
        }

        var map: [String: FileFingerprint] = [:]
        var dirs: Set<String> = [""]

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            guard let values = try? itemURL.resourceValues(forKeys: Set(keys)) else {
                continue
            }

            if values.isDirectory == true {
                if shouldIgnore(component: name, ignoredDirectoryNames: ignoredDirectoryNames) {
                    enumerator.skipDescendants()
                    continue
                }
                if let relative = relativePath(for: itemURL, rootPrefix: rootPrefix),
                   !containsIgnoredComponent(relative, ignoredDirectoryNames: ignoredDirectoryNames) {
                    dirs.insert(relative)
                } else {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true else { continue }
            if shouldIgnore(component: name, ignoredDirectoryNames: ignoredDirectoryNames) {
                continue
            }
            guard let relative = relativePath(for: itemURL, rootPrefix: rootPrefix),
                  !containsIgnoredComponent(relative, ignoredDirectoryNames: ignoredDirectoryNames) else {
                continue
            }
            let size = UInt64(values.fileSize ?? 0)
            let mtime = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            map[relative] = FileFingerprint(size: size, modifiedAtMs: mtime)
        }

        return RecursiveDirectorySnapshot(entries: map, directories: dirs)
    }

    private static func relativePath(for itemURL: URL, rootPrefix: String) -> String? {
        let fullPath = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard fullPath.hasPrefix(rootPrefix) else { return nil }
        let relative = String(fullPath.dropFirst(rootPrefix.count))
            .replacingOccurrences(of: "\\", with: "/")
        return relative.isEmpty ? nil : relative
    }

    private static func containsIgnoredComponent(
        _ relativePath: String,
        ignoredDirectoryNames: Set<String>
    ) -> Bool {
        relativePath.split(separator: "/").contains { segment in
            shouldIgnore(component: String(segment), ignoredDirectoryNames: ignoredDirectoryNames)
        }
    }
}
