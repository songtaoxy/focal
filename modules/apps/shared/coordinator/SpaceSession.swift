import Foundation
import FocalCore

/// Change summary emitted after debounced filesystem reconciliation.
public struct SpaceSessionChangeEvent: Sendable, Equatable {
    public let changedRelativePaths: [String]
    public let updatedCount: Int
    public let deletedCount: Int
    public let viewPresetsReloaded: Bool

    public init(
        changedRelativePaths: [String],
        updatedCount: Int,
        deletedCount: Int,
        viewPresetsReloaded: Bool
    ) {
        self.changedRelativePaths = changedRelativePaths
        self.updatedCount = updatedCount
        self.deletedCount = deletedCount
        self.viewPresetsReloaded = viewPresetsReloaded
    }
}

/// Snapshot returned when a `SpaceSession` finishes opening.
public struct SpaceOpenResult: Sendable, Equatable {
    public let viewSpecs: [ViewSpec]
    public let viewIssues: [ViewSpecLoadIssue]
    public let indexedFileCount: Int
    public let usedFallbackViews: Bool

    public init(
        viewSpecs: [ViewSpec],
        viewIssues: [ViewSpecLoadIssue],
        indexedFileCount: Int,
        usedFallbackViews: Bool
    ) {
        self.viewSpecs = viewSpecs
        self.viewIssues = viewIssues
        self.indexedFileCount = indexedFileCount
        self.usedFallbackViews = usedFallbackViews
    }
}

/// Errors emitted by `SpaceSession` coordination routines.
public enum SpaceSessionError: Error, Sendable, Equatable {
    case taskNotFound(AnchorID)
    case invalidRelativePath(String)
    case emptyTaskTitle
}

/// Actor owning a single workspace's store, codec, view engine, sync transport, watcher, and byte undo.
public actor SpaceSession {
    public typealias ChangeHandler = @Sendable (SpaceSessionChangeEvent) async -> Void

    public let space: SpaceDescriptor
    public let repoRootURL: URL
    public let syncBusURL: URL
    public let databaseURL: URL
    public let store: FocalTaskStore
    public let codec: FocalCodec
    public let viewSpecLoader: ViewSpecLoader
    public let syncTransport: FileBusSyncTransport
    public let watcher: DebouncedFSWatcher
    public let undoController: ByteUndoController
    public let pathCUndo: PathCFileUndoController

    enum UndoSource: Sendable {
        case byte
        case pathC
    }

    var activeVault: VaultDescriptor?
    var activeFilterConfig: VaultFilterConfig
    var lastVaultScanResult: VaultScanResult?
    var undoSourceStack: [UndoSource] = []
    var redoSourceStack: [UndoSource] = []
    var consumedSpoolFingerprints: Set<String> = []

    private var indexedPaths: Set<String> = []
    private var viewSpecs: [ViewSpec]
    private var viewIssues: [ViewSpecLoadIssue] = []
    private var onExternalChange: ChangeHandler?
    private var isOpened: Bool = false

    public init(
        space: SpaceDescriptor,
        deviceID: String = "local-device",
        databaseURL: URL? = nil,
        codec: FocalCodec = FocalCodec(),
        viewSpecLoader: ViewSpecLoader = ViewSpecLoader(),
        debounceNanoseconds: UInt64 = 50_000_000,
        vault: VaultDescriptor? = nil,
        globalFilterConfig: VaultFilterConfig = .defaultGlobal
    ) throws {
        self.space = space
        self.activeVault = vault
        self.activeFilterConfig = globalFilterConfig
        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let busURL = URL(fileURLWithPath: space.syncBusPath, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let resolvedDB = databaseURL
            ?? vault.map { VaultRegistryStore.databaseURL(for: $0.id) }
            ?? Self.defaultDatabaseURL(for: space.id)
        try FileManager.default.createDirectory(
            at: resolvedDB.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        self.repoRootURL = repoURL
        self.syncBusURL = busURL
        self.databaseURL = resolvedDB
        self.store = try FocalTaskStore(databaseURL: resolvedDB)
        self.codec = codec
        self.viewSpecLoader = viewSpecLoader
        self.viewSpecs = viewSpecLoader.fallbackPresets
        self.syncTransport = FileBusSyncTransport(busRootURL: busURL, spaceID: space.id, deviceID: deviceID)
        self.watcher = DebouncedFSWatcher(directoryURL: repoURL, debounceNanoseconds: debounceNanoseconds)
        self.undoController = ByteUndoController(repoRootURL: repoURL, codec: codec)
        self.pathCUndo = PathCFileUndoController(repoRootURL: repoURL)
    }

    /// Opens the space fully off `@MainActor`, creating and indexing the SQLite store in background.
    public static func openInBackground(
        space: SpaceDescriptor,
        deviceID: String = "local-device",
        databaseURL: URL? = nil,
        onExternalChange: ChangeHandler? = nil
    ) async throws -> (session: SpaceSession, openResult: SpaceOpenResult) {
        let session = try await Task.detached(priority: .userInitiated) {
            try SpaceSession(space: space, deviceID: deviceID, databaseURL: databaseURL)
        }.value
        let result = try await session.open(onExternalChange: onExternalChange)
        return (session, result)
    }

    /// Prepares layout, binds undo reindexing, loads view presets, indexes all markdown, and starts watcher.
    public func open(onExternalChange: ChangeHandler? = nil) async throws -> SpaceOpenResult {
        self.onExternalChange = onExternalChange
        try await syncTransport.ensureLayout()
        await bindUndoReindexHandler()
        let presetResult = reloadViewPresets()
        let indexedCount = try await reindexAll()
        #if os(iOS)
        do {
            try await watcher.start { [weak self] changed in
                await self?.handleWatcherChanges(changed)
            }
        } catch {
            // iOS File Provider / iCloud Drive folders may reject O_EVTONLY watching;
            // degrade gracefully and rely on foreground reindexAll().
        }
        #else
        try await watcher.start { [weak self] changed in
            await self?.handleWatcherChanges(changed)
        }
        #endif
        isOpened = true
        return SpaceOpenResult(
            viewSpecs: presetResult.specs,
            viewIssues: presetResult.issues,
            indexedFileCount: indexedCount,
            usedFallbackViews: presetResult.usedFallback
        )
    }

    /// Stops filesystem watching and closes the derived SQLite task store.
    public func close() async {
        await watcher.stop()
        await store.close()
        onExternalChange = nil
        isOpened = false
    }

    public func currentViewSpecs() -> [ViewSpec] { viewSpecs }
    public func currentViewIssues() -> [ViewSpecLoadIssue] { viewIssues }
    public func isSessionOpen() -> Bool { isOpened }

    /// Reloads `views/*.json` presets using fault-isolated decoding.
    @discardableResult
    public func reloadViewPresets() -> ViewSpecLoadResult {
        let viewsURL = repoRootURL.appendingPathComponent("views", isDirectory: true)
        let result = viewSpecLoader.loadDirectory(at: viewsURL)
        self.viewSpecs = result.specs
        self.viewIssues = result.issues
        return result
    }

    /// Incrementally scans and indexes every `.md` document under the space root.
    @discardableResult
    public func reindexAll() async throws -> Int {
        if activeVault != nil {
            let scan = try await syncVaultRepository()
            return scan.records.count
        }
        _ = try await reconcilePathCSyncBusIfNeeded()
        let files = Self.collectMarkdownFiles(under: repoRootURL)
        var presentPaths = Set<String>()
        var updatedCount = 0
        for file in files {
            if Self.isPathCManagedMarkdown(file.relativePath) { continue }
            presentPaths.insert(file.relativePath)
            if try await reindexFile(relativePath: file.relativePath, fileURL: file.url) {
                updatedCount += 1
            }
        }
        for stalePath in indexedPaths where !presentPaths.contains(stalePath) {
            try await store.deleteDocument(projectPath: stalePath)
        }
        indexedPaths = presentPaths
        updatedCount += try await syncPathCRepository()
        return updatedCount
    }

    /// Reindexes a single relative markdown file, returning `true` if rows were rewritten.
    @discardableResult
    public func reindexFile(
        relativePath: String,
        content: Data? = nil,
        fileMtime: Double? = nil
    ) async throws -> Bool {
        let validated: String
        do {
            validated = try AtomicFileWriter.validateRelativePath(relativePath)
        } catch {
            throw SpaceSessionError.invalidRelativePath(relativePath)
        }
        let fileURL = repoRootURL.appendingPathComponent(validated)
        return try await reindexFile(relativePath: validated, fileURL: fileURL, content: content, fileMtime: fileMtime)
    }

    /// Compiles and executes a declarative `ViewSpec` against the derived SQLite store.
    public func applyView(_ spec: ViewSpec, includePrivate: Bool? = nil) async throws -> ViewSnapshot {
        let compiled = try ViewQueryCompiler.compile(spec)
        let effectiveQuery = Self.applyingPrivacy(compiled, includePrivate: includePrivate)
        return try await ViewQueryCompiler.execute(effectiveQuery, spec: spec, on: store)
    }

    /// Atomically toggles or sets a task's status through `ByteUndoController` and reindexes.
    @discardableResult
    public func toggleStatus(
        anchorID: AnchorID,
        to newStatus: TaskStatus? = nil,
        scope: String = "default"
    ) async throws -> ByteUndoEntry {
        guard let task = try await store.fetchTask(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        if let entry = try await togglePathCTaskStatusIfNeeded(
            anchorID: anchorID,
            previousStatus: task.status,
            newStatus: newStatus,
            scope: scope
        ) {
            return entry
        }
        await bindUndoReindexHandler()
        let targetStatus = newStatus ?? Self.nextToggledStatus(from: task.status)
        let patch = TaskLinePatch(anchorID: anchorID, newStatus: targetStatus)
        let entry = try await undoController.applyAndRecord(
            patches: [patch],
            relativeFilePath: task.projectPath,
            scope: scope,
            label: "Status \(targetStatus.dslToken)"
        )
        recordUndoSource(.byte)
        return entry
    }

    public func undo(filePath: String? = nil, scope: String? = nil) async throws -> ByteUndoEntry? {
        try await performUnifiedUndo(filePath: filePath, scope: scope)
    }

    public func redo(filePath: String? = nil, scope: String? = nil) async throws -> ByteUndoEntry? {
        try await performUnifiedRedo(filePath: filePath, scope: scope)
    }

    public func undoState(filePath: String? = nil, scope: String? = nil) async -> ByteUndoState {
        await combinedUndoState(filePath: filePath, scope: scope)
    }

    /// Executes full-text search through SQLite FTS5 with optional privacy filtering.
    public func searchFTS(query: String, limit: Int = 50, includePrivate: Bool = true) async throws -> [TaskNode] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let nodes = try await store.searchFTS(query: trimmed, limit: limit)
        if includePrivate { return nodes }
        return nodes.filter { !$0.meta.isPrivate }
    }

    private func bindUndoReindexHandler() async {
        await undoController.setReindexHandler { [weak self] _, relativePath, data in
            guard let self else { return }
            try await self.reindexFile(relativePath: relativePath, content: data)
        }
    }

    private func reindexFile(
        relativePath: String,
        fileURL: URL,
        content: Data? = nil,
        fileMtime: Double? = nil
    ) async throws -> Bool {
        if Self.isPathCManagedMarkdown(relativePath) {
            return try await syncPathCRepository() > 0
        }
        let data = try content ?? Data(contentsOf: fileURL)
        let mtime = fileMtime ?? Self.fileModificationTime(at: fileURL)
        let hash = Self.contentHashHex(for: data)
        let parsed = try codec.parseDocument(utf8: data, projectPath: relativePath)
        if parsed.tasks.isEmpty {
            try await store.deleteDocument(projectPath: relativePath)
            return false
        }
        let changed = try await store.upsertDocumentIfChanged(parsed, fileMtime: mtime, contentHash: hash)
        indexedPaths.insert(relativePath)
        return changed
    }

    private func handleWatcherChanges(_ changedRelativePaths: [String]) async {
        if activeVault != nil {
            let viewsChanged = changedRelativePaths.contains {
                let n = $0.replacingOccurrences(of: "\\", with: "/")
                return n.hasPrefix("views/") && n.lowercased().hasSuffix(".json")
            }
            let markdownChanged = changedRelativePaths.contains {
                let n = $0.replacingOccurrences(of: "\\", with: "/")
                return n.lowercased().hasSuffix(".md") && !Self.isHiddenPath(n)
            }
            guard viewsChanged || markdownChanged else { return }
            if viewsChanged { _ = reloadViewPresets() }
            let prevMtimes = lastVaultScanResult?.mtimesByPath
            let scan = try? await syncVaultRepository()
            let nextCount = scan?.records.count ?? 0
            let dataChanged = viewsChanged || (scan?.mtimesByPath != prevMtimes)
            if dataChanged, let onExternalChange {
                await onExternalChange(SpaceSessionChangeEvent(
                    changedRelativePaths: changedRelativePaths,
                    updatedCount: nextCount,
                    deletedCount: 0,
                    viewPresetsReloaded: viewsChanged
                ))
            }
            return
        }
        var updatedCount = 0
        var deletedCount = 0
        var viewsChanged = false
        var pathCChanged = false
        for rawPath in changedRelativePaths {
            let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
            if normalized.hasPrefix("views/") && normalized.lowercased().hasSuffix(".json") {
                viewsChanged = true
                continue
            }
            guard normalized.lowercased().hasSuffix(".md"), !Self.isHiddenPath(normalized) else {
                continue
            }
            if Self.isPathCManagedMarkdown(normalized) {
                pathCChanged = true
                continue
            }
            let fileURL = repoRootURL.appendingPathComponent(normalized)
            if Self.fileExists(at: fileURL) {
                if (try? await reindexFile(relativePath: normalized, fileURL: fileURL)) == true {
                    updatedCount += 1
                }
            } else if indexedPaths.remove(normalized) != nil {
                try? await store.deleteDocument(projectPath: normalized)
                deletedCount += 1
            }
        }
        if pathCChanged {
            updatedCount += (try? await syncPathCRepository()) ?? 0
        }
        if viewsChanged { _ = reloadViewPresets() }
        if updatedCount > 0 || deletedCount > 0 || viewsChanged, let onExternalChange {
            let event = SpaceSessionChangeEvent(
                changedRelativePaths: changedRelativePaths,
                updatedCount: updatedCount,
                deletedCount: deletedCount,
                viewPresetsReloaded: viewsChanged
            )
            await onExternalChange(event)
        }
    }
}
