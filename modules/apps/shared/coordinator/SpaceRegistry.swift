import Foundation
import FocalCore

/// Errors emitted by `SpaceRegistry` multi-workspace coordination.
public enum SpaceRegistryError: Error, Sendable, Equatable {
    case spaceNotFound(String)
}

/// Aggregated filesystem change notification emitted for an active or background space.
public struct SpaceRegistryChangeEvent: Sendable, Equatable {
    public let spaceID: String
    public let changedRelativePaths: [String]
    public let sessionEvent: SpaceSessionChangeEvent?
    public let isActiveSpace: Bool
    public let timestamp: Date

    public init(
        spaceID: String,
        changedRelativePaths: [String],
        sessionEvent: SpaceSessionChangeEvent? = nil,
        isActiveSpace: Bool,
        timestamp: Date = Date()
    ) {
        self.spaceID = spaceID
        self.changedRelativePaths = changedRelativePaths
        self.sessionEvent = sessionEvent
        self.isActiveSpace = isActiveSpace
        self.timestamp = timestamp
    }
}

/// Actor owning isolated Multi-Space descriptors, sessions, and recursive `DebouncedFSWatcher` instances.
/// All filesystem, watcher, and SQLite work executes off `@MainActor`.
public actor SpaceRegistry {
    public typealias ChangeListener = @Sendable (SpaceRegistryChangeEvent) async -> Void

    private var descriptors: [String: SpaceDescriptor] = [:]
    private var sessions: [String: SpaceSession] = [:]
    private var watchers: [String: DebouncedFSWatcher] = [:]
    private var backgroundWatcherIDs: Set<String> = []
    private var activeSpaceID: String?
    private var pendingBackgroundEvents: [SpaceRegistryChangeEvent] = []
    private var changeListener: ChangeListener?

    private let deviceID: String
    private let debounceNanoseconds: UInt64
    private let maxBufferedEvents: Int

    public init(
        initialSpaces: [SpaceDescriptor] = [],
        deviceID: String = "local-device",
        debounceNanoseconds: UInt64 = 50_000_000,
        maxBufferedEvents: Int = 200
    ) {
        self.deviceID = deviceID
        self.debounceNanoseconds = debounceNanoseconds
        self.maxBufferedEvents = max(1, maxBufferedEvents)
        for space in initialSpaces {
            descriptors[space.id] = space
        }
    }

    public func setChangeListener(_ listener: ChangeListener?) {
        self.changeListener = listener
    }

    public func register(_ space: SpaceDescriptor) {
        descriptors[space.id] = space
    }

    /// Removes a space descriptor, stopping any associated watcher and closing its session.
    public func unregister(spaceID: String) async {
        await stopBackgroundWatcherIfNeeded(for: spaceID)
        if let session = sessions.removeValue(forKey: spaceID) {
            await session.close()
        }
        watchers.removeValue(forKey: spaceID)
        descriptors.removeValue(forKey: spaceID)
        pendingBackgroundEvents.removeAll { $0.spaceID == spaceID }
        if activeSpaceID == spaceID {
            activeSpaceID = nil
        }
    }

    public func allSpaces() -> [SpaceDescriptor] {
        descriptors.values.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
    }

    public func descriptor(for spaceID: String) -> SpaceDescriptor? {
        descriptors[spaceID]
    }

    public func session(for spaceID: String) -> SpaceSession? {
        sessions[spaceID]
    }

    public func watcher(for spaceID: String) -> DebouncedFSWatcher? {
        watchers[spaceID] ?? sessions[spaceID]?.watcher
    }

    public func currentActiveSpaceID() -> String? { activeSpaceID }

    public func currentActiveSpace() -> SpaceDescriptor? {
        guard let activeSpaceID else { return nil }
        return descriptors[activeSpaceID]
    }

    public func currentActiveSession() -> SpaceSession? {
        guard let activeSpaceID else { return nil }
        return sessions[activeSpaceID]
    }

    /// Starts a dedicated recursive watcher for an unopened background space.
    public func startBackgroundWatcher(for spaceID: String) async throws {
        guard let space = descriptors[spaceID] else {
            throw SpaceRegistryError.spaceNotFound(spaceID)
        }
        if sessions[spaceID] != nil || backgroundWatcherIDs.contains(spaceID) {
            return
        }
        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        let watcher = DebouncedFSWatcher(
            directoryURL: repoURL,
            debounceNanoseconds: debounceNanoseconds,
            recursive: true
        )
        try await watcher.start { [weak self] changedPaths in
            await self?.recordBackgroundPaths(spaceID: spaceID, changedPaths: changedPaths)
        }
        watchers[spaceID] = watcher
        backgroundWatcherIDs.insert(spaceID)
    }

    /// Opens a workspace session completely off `@MainActor` and attaches its watcher reference.
    public func openSession(
        for spaceID: String,
        databaseURL: URL? = nil
    ) async throws -> (session: SpaceSession, openResult: SpaceOpenResult) {
        guard let space = descriptors[spaceID] else {
            throw SpaceRegistryError.spaceNotFound(spaceID)
        }
        await stopBackgroundWatcherIfNeeded(for: spaceID)
        if let existing = sessions.removeValue(forKey: spaceID) {
            await existing.close()
        }
        let opened = try await SpaceSession.openInBackground(
            space: space,
            deviceID: deviceID,
            databaseURL: databaseURL
        ) { [weak self] event in
            await self?.recordSessionEvent(spaceID: spaceID, event: event)
        }
        sessions[spaceID] = opened.session
        watchers[spaceID] = opened.session.watcher
        return opened
    }

    /// Switches the active workspace with physical repo/store isolation.
    public func switchTo(
        spaceID: String,
        databaseURL: URL? = nil,
        keepPreviousSessionOpen: Bool = true
    ) async throws -> (space: SpaceDescriptor, session: SpaceSession, openResult: SpaceOpenResult?) {
        guard let space = descriptors[spaceID] else {
            throw SpaceRegistryError.spaceNotFound(spaceID)
        }
        let previousID = activeSpaceID
        let targetSession: SpaceSession
        let openResult: SpaceOpenResult?
        if let existing = sessions[spaceID] {
            targetSession = existing
            openResult = nil
        } else {
            let opened = try await openSession(for: spaceID, databaseURL: databaseURL)
            targetSession = opened.session
            openResult = opened.openResult
        }
        activeSpaceID = spaceID
        if !keepPreviousSessionOpen, let previousID, previousID != spaceID {
            if let previous = sessions.removeValue(forKey: previousID) {
                await previous.close()
            }
            watchers.removeValue(forKey: previousID)
        }
        return (space, targetSession, openResult)
    }

    /// Drains buffered change events (optionally filtered to a single space).
    public func drainBackgroundEvents(spaceID: String? = nil) -> [SpaceRegistryChangeEvent] {
        guard let spaceID else {
            defer { pendingBackgroundEvents.removeAll() }
            return pendingBackgroundEvents
        }
        let matched = pendingBackgroundEvents.filter { $0.spaceID == spaceID }
        pendingBackgroundEvents.removeAll { $0.spaceID == spaceID }
        return matched
    }

    /// Stops every watcher and closes every open session across all spaces.
    public func closeAll() async {
        for spaceID in Array(backgroundWatcherIDs) {
            await stopBackgroundWatcherIfNeeded(for: spaceID)
        }
        let openSessions = Array(sessions.values)
        sessions.removeAll()
        watchers.removeAll()
        activeSpaceID = nil
        for session in openSessions {
            await session.close()
        }
    }

    private func stopBackgroundWatcherIfNeeded(for spaceID: String) async {
        guard backgroundWatcherIDs.remove(spaceID) != nil else { return }
        if let watcher = watchers.removeValue(forKey: spaceID) {
            await watcher.stop()
        }
    }

    private func recordSessionEvent(spaceID: String, event: SpaceSessionChangeEvent) async {
        let wrapped = SpaceRegistryChangeEvent(
            spaceID: spaceID,
            changedRelativePaths: event.changedRelativePaths,
            sessionEvent: event,
            isActiveSpace: activeSpaceID == spaceID
        )
        await emit(wrapped)
    }

    private func recordBackgroundPaths(spaceID: String, changedPaths: [String]) async {
        let wrapped = SpaceRegistryChangeEvent(
            spaceID: spaceID,
            changedRelativePaths: changedPaths,
            sessionEvent: nil,
            isActiveSpace: activeSpaceID == spaceID
        )
        await emit(wrapped)
    }

    private func emit(_ event: SpaceRegistryChangeEvent) async {
        pendingBackgroundEvents.append(event)
        if pendingBackgroundEvents.count > maxBufferedEvents {
            let overflow = pendingBackgroundEvents.count - maxBufferedEvents
            pendingBackgroundEvents.removeFirst(overflow)
        }
        if let changeListener {
            await changeListener(event)
        }
    }
}
