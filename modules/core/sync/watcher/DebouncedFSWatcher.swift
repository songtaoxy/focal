import Foundation

/// Metadata fingerprint for a single file used to compute deterministic directory diffs.
public struct FileFingerprint: Sendable, Equatable, Hashable {
    public let size: UInt64
    public let modifiedAtMs: Int64

    public init(size: UInt64, modifiedAtMs: Int64) {
        self.size = size
        self.modifiedAtMs = modifiedAtMs
    }
}

/// Snapshot of non-hidden files inside a single watched directory level.
public struct DirectorySnapshot: Sendable, Equatable {
    public let entries: [String: FileFingerprint]

    public init(entries: [String: FileFingerprint] = [:]) {
        self.entries = entries
    }

    /// Returns sorted relative paths that were added, modified, or removed since `previous`.
    public func changedPaths(from previous: DirectorySnapshot) -> [String] {
        var changed: Set<String> = []
        for (path, fp) in entries where previous.entries[path] != fp {
            changed.insert(path)
        }
        for path in previous.entries.keys where entries[path] == nil {
            changed.insert(path)
        }
        return changed.sorted()
    }

    public static func capture(directoryURL: URL, fileManager: FileManager = .default) -> DirectorySnapshot {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return DirectorySnapshot()
        }

        var map: [String: FileFingerprint] = [:]
        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix(".tmp-") { continue }
            guard let values = try? item.resourceValues(
                forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
            ), values.isRegularFile == true else {
                continue
            }
            let size = UInt64(values.fileSize ?? 0)
            let mtime = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            map[name] = FileFingerprint(size: size, modifiedAtMs: mtime)
        }
        return DirectorySnapshot(entries: map)
    }
}

/// Debounced file-system change detector supporting recursive subdirectory `DispatchSource` watching.
public actor DebouncedFSWatcher {
    public let directoryURL: URL
    public let debounceNanoseconds: UInt64
    public let recursive: Bool
    public let ignoredDirectoryNames: Set<String>

    private var lastFlatSnapshot: DirectorySnapshot
    private var lastRecursiveSnapshot: RecursiveDirectorySnapshot
    private var pendingTask: Task<Void, Never>?
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var handler: (@Sendable ([String]) async -> Void)?

    public init(
        directoryURL: URL,
        debounceNanoseconds: UInt64 = 50_000_000,
        recursive: Bool = true,
        ignoredDirectoryNames: Set<String> = RecursiveDirectorySnapshot.defaultIgnoredDirectories
    ) {
        self.directoryURL = directoryURL
        self.debounceNanoseconds = debounceNanoseconds
        self.recursive = recursive
        self.ignoredDirectoryNames = ignoredDirectoryNames
        if recursive {
            self.lastFlatSnapshot = DirectorySnapshot()
            self.lastRecursiveSnapshot = RecursiveDirectorySnapshot.capture(
                directoryURL: directoryURL,
                ignoredDirectoryNames: ignoredDirectoryNames
            )
        } else {
            self.lastFlatSnapshot = DirectorySnapshot.capture(directoryURL: directoryURL)
            self.lastRecursiveSnapshot = RecursiveDirectorySnapshot()
        }
    }

    /// Starts watching the root directory (and all non-ignored subdirectories when `recursive` is true).
    public func start(onChange: @Sendable @escaping ([String]) async -> Void) throws {
        stop()
        self.handler = onChange
        if recursive {
            let snapshot = RecursiveDirectorySnapshot.capture(
                directoryURL: directoryURL,
                ignoredDirectoryNames: ignoredDirectoryNames
            )
            self.lastRecursiveSnapshot = snapshot
            try attachDirectorySource(relativePath: "", required: true)
            for relativeDir in snapshot.directories.sorted() where !relativeDir.isEmpty {
                try? attachDirectorySource(relativePath: relativeDir, required: false)
            }
        } else {
            self.lastFlatSnapshot = DirectorySnapshot.capture(directoryURL: directoryURL)
            try attachDirectorySource(relativePath: "", required: true)
        }
    }

    /// Triggers a trailing-edge debounced diff evaluation (also callable directly in tests).
    public func notifyChangeBurst() {
        pendingTask?.cancel()
        let delay = debounceNanoseconds
        pendingTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.flushDiff()
        }
    }

    /// Immediately computes and emits changed relative paths and syncs subdirectory watchers.
    @discardableResult
    public func flushDiff() async -> [String] {
        let changed: [String]
        if recursive {
            let current = RecursiveDirectorySnapshot.capture(
                directoryURL: directoryURL,
                ignoredDirectoryNames: ignoredDirectoryNames
            )
            changed = current.changedPaths(from: lastRecursiveSnapshot)
            syncDirectorySources(from: lastRecursiveSnapshot, to: current)
            lastRecursiveSnapshot = current
        } else {
            let current = DirectorySnapshot.capture(directoryURL: directoryURL)
            changed = current.changedPaths(from: lastFlatSnapshot)
            lastFlatSnapshot = current
        }
        if !changed.isEmpty, let handler {
            await handler(changed)
        }
        return changed
    }

    /// Returns sorted relative directory paths currently monitored (`""` is the root directory).
    public func watchedDirectoryPaths() -> [String] {
        sources.keys.sorted()
    }

    /// Cancels all pending timers and releases every root and subdirectory `DispatchSource`.
    public func stop() {
        pendingTask?.cancel()
        pendingTask = nil
        for dispatchSource in sources.values {
            dispatchSource.cancel()
        }
        sources.removeAll()
    }

    private func syncDirectorySources(
        from previous: RecursiveDirectorySnapshot,
        to current: RecursiveDirectorySnapshot
    ) {
        for removed in current.removedDirectories(from: previous) where !removed.isEmpty {
            if let source = sources.removeValue(forKey: removed) {
                source.cancel()
            }
        }
        for added in current.addedDirectories(from: previous) where !added.isEmpty {
            if sources[added] == nil {
                try? attachDirectorySource(relativePath: added, required: false)
            }
        }
    }

    private func attachDirectorySource(relativePath: String, required: Bool) throws {
        let targetURL = relativePath.isEmpty
            ? directoryURL
            : directoryURL.appendingPathComponent(relativePath, isDirectory: true)
        let fd = open(targetURL.path, O_EVTONLY)
        guard fd >= 0 else {
            if required {
                throw SyncBusError.ioFailure("Failed to open directory for watching: \(targetURL.path)")
            }
            return
        }

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        dispatchSource.setEventHandler(handler: Self.makeEventHandler(for: self))
        dispatchSource.setCancelHandler {
            close(fd)
        }
        sources[relativePath] = dispatchSource
        dispatchSource.resume()
    }

    private nonisolated static func makeEventHandler(for watcher: DebouncedFSWatcher) -> () -> Void {
        { [weak watcher] in
            guard let watcher else { return }
            Task { await watcher.notifyChangeBurst() }
        }
    }
}
