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

/// Snapshot of non-hidden files inside a watched directory.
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

/// Debounced file-system change detector abstracting `DispatchSource` and deterministic snapshot diffs.
public actor DebouncedFSWatcher {
    public let directoryURL: URL
    public let debounceNanoseconds: UInt64

    private var lastSnapshot: DirectorySnapshot
    private var pendingTask: Task<Void, Never>?
    private var dirFD: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var handler: (@Sendable ([String]) async -> Void)?

    public init(directoryURL: URL, debounceNanoseconds: UInt64 = 50_000_000) {
        self.directoryURL = directoryURL
        self.debounceNanoseconds = debounceNanoseconds
        self.lastSnapshot = DirectorySnapshot.capture(directoryURL: directoryURL)
    }

    public func start(onChange: @Sendable @escaping ([String]) async -> Void) throws {
        stop()
        self.handler = onChange
        self.lastSnapshot = DirectorySnapshot.capture(directoryURL: directoryURL)

        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else {
            throw SyncBusError.ioFailure("Failed to open directory for watching: \(directoryURL.path)")
        }
        self.dirFD = fd

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        dispatchSource.setEventHandler(handler: Self.makeEventHandler(for: self))
        dispatchSource.setCancelHandler {
            close(fd)
        }
        self.source = dispatchSource
        dispatchSource.resume()
    }

    private nonisolated static func makeEventHandler(for watcher: DebouncedFSWatcher) -> () -> Void {
        { [weak watcher] in
            guard let watcher else { return }
            Task { await watcher.notifyChangeBurst() }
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

    /// Immediately computes and emits changed paths relative to the last observed snapshot.
    @discardableResult
    public func flushDiff() async -> [String] {
        let current = DirectorySnapshot.capture(directoryURL: directoryURL)
        let changed = current.changedPaths(from: lastSnapshot)
        lastSnapshot = current
        if !changed.isEmpty, let handler {
            await handler(changed)
        }
        return changed
    }

    public func stop() {
        pendingTask?.cancel()
        pendingTask = nil
        if let source {
            source.cancel()
            self.source = nil
            self.dirFD = -1
        } else if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }
    }
}
