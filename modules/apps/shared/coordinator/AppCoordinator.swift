import Combine
import Foundation
import FocalCore

/// Cross-platform `@MainActor` UI state coordinator strictly free of direct disk, DB, or network I/O.
/// All storage and filesystem operations execute inside `SpaceSession` and detached background tasks.
@MainActor
public final class AppCoordinator: ObservableObject {
    @Published public private(set) var activeSession: SpaceSession?
    @Published public private(set) var activeSpace: SpaceDescriptor?
    @Published public private(set) var viewPresets: [ViewSpec]
    @Published public private(set) var viewLoadIssues: [ViewSpecLoadIssue] = []
    @Published public private(set) var selectedViewSpec: ViewSpec?
    @Published public private(set) var snapshot: TaskGridSnapshot?
    @Published public private(set) var searchResults: [TaskNode]?
    @Published public private(set) var activeSearchQuery: String = ""
    @Published public private(set) var includePrivate: Bool = true
    @Published public private(set) var undoState: ByteUndoState = .empty
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var errorBannerMessage: String?
    @Published public private(set) var highlightedTaskAnchor: AnchorID?
    @Published public private(set) var pendingCaptureDraft: String?

    public var canUndo: Bool { undoState.canUndo }
    public var canRedo: Bool { undoState.canRedo }

    public init(initialViewPresets: [ViewSpec] = ViewSpec.builtInDefaults) {
        self.viewPresets = initialViewPresets
        self.selectedViewSpec = initialViewPresets.first(where: { $0.id == ViewSpec.defaultTodayFocus.id })
            ?? initialViewPresets.first
    }

    /// Opens a workspace on a background task, loads presets, indexes files, and refreshes the active view.
    public func openSpace(
        _ space: SpaceDescriptor,
        deviceID: String = "local-device",
        databaseURL: URL? = nil
    ) async {
        isLoading = true
        errorBannerMessage = nil
        if let previous = activeSession {
            await previous.close()
            activeSession = nil
        }
        do {
            let opened = try await SpaceSession.openInBackground(
                space: space,
                deviceID: deviceID,
                databaseURL: databaseURL
            ) { [weak self] event in
                Task { @MainActor [weak self] in
                    await self?.handleSessionChange(event)
                }
            }
            activeSession = opened.session
            activeSpace = space
            viewPresets = opened.openResult.viewSpecs
            viewLoadIssues = opened.openResult.viewIssues
            selectedViewSpec = resolvePreferredView(from: opened.openResult.viewSpecs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    /// Closes the active session and clears derived UI snapshots.
    public func closeActiveSpace() async {
        if let session = activeSession {
            await session.close()
        }
        activeSession = nil
        activeSpace = nil
        snapshot = nil
        searchResults = nil
        activeSearchQuery = ""
        undoState = .empty
        highlightedTaskAnchor = nil
    }

    public func selectView(_ spec: ViewSpec) async {
        selectedViewSpec = spec
        await refreshActiveView()
    }

    public func selectView(id: String) async {
        guard let target = viewPresets.first(where: { $0.id == id }) else {
            errorBannerMessage = "View preset not found: \(id)"
            return
        }
        await selectView(target)
    }

    public func refreshActiveView() async {
        guard let session = activeSession, let spec = selectedViewSpec else {
            snapshot = nil
            return
        }
        do {
            let viewSnapshot = try await session.applyView(spec, includePrivate: includePrivate)
            snapshot = viewSnapshot.grid
        } catch {
            presentError(error)
        }
    }

    public func reindexAll() async {
        guard let session = activeSession else { return }
        isLoading = true
        do {
            _ = try await session.reindexAll()
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    public func setIncludePrivate(_ include: Bool) async {
        guard includePrivate != include else { return }
        includePrivate = include
        await refreshActiveView()
        if !activeSearchQuery.isEmpty {
            await searchFTS(query: activeSearchQuery)
        }
    }

    public func toggleTaskStatus(anchorID: AnchorID, to newStatus: TaskStatus? = nil) async {
        guard let session = activeSession else { return }
        do {
            _ = try await session.toggleStatus(anchorID: anchorID, to: newStatus)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
    }

    public func undo() async {
        guard let session = activeSession else { return }
        do {
            _ = try await session.undo()
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
    }

    public func redo() async {
        guard let session = activeSession else { return }
        do {
            _ = try await session.redo()
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
    }

    public func searchFTS(query: String, limit: Int = 50) async {
        activeSearchQuery = query
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = nil
            return
        }
        guard let session = activeSession else {
            searchResults = []
            return
        }
        do {
            searchResults = try await session.searchFTS(
                query: trimmed,
                limit: limit,
                includePrivate: includePrivate
            )
        } catch {
            presentError(error)
        }
    }

    public func clearSearch() {
        activeSearchQuery = ""
        searchResults = nil
    }

    public func dismissError() {
        errorBannerMessage = nil
    }

    public func consumePendingCaptureDraft() -> String? {
        defer { pendingCaptureDraft = nil }
        return pendingCaptureDraft
    }

    /// Parses and dispatches a `focal://` deep link via `FocalIntentRoutes`.
    @discardableResult
    public func handleDeepLink(_ url: URL) async -> Bool {
        guard let route = FocalIntentRoutes.parse(url) else { return false }
        switch route {
        case let .capture(text, _):
            pendingCaptureDraft = text ?? ""
            return true
        case let .view(id):
            await selectView(id: id)
            return true
        case let .task(anchorID, action):
            highlightedTaskAnchor = anchorID
            if let mapped = Self.status(for: action) {
                await toggleTaskStatus(anchorID: anchorID, to: mapped)
            } else if action == .toggleDone {
                await toggleTaskStatus(anchorID: anchorID, to: nil)
            }
            return true
        case let .undo(_, redo):
            if redo {
                await self.redo()
            } else {
                await self.undo()
            }
            return true
        }
    }

    private func handleSessionChange(_ event: SpaceSessionChangeEvent) async {
        guard let session = activeSession else { return }
        if event.viewPresetsReloaded {
            let specs = await session.currentViewSpecs()
            let issues = await session.currentViewIssues()
            viewPresets = specs
            viewLoadIssues = issues
            selectedViewSpec = resolvePreferredView(from: specs)
        }
        await refreshActiveView()
        await refreshUndoState()
    }

    private func refreshUndoState() async {
        guard let session = activeSession else {
            undoState = .empty
            return
        }
        undoState = await session.undoState()
    }

    private func resolvePreferredView(from specs: [ViewSpec]) -> ViewSpec? {
        if let currentID = selectedViewSpec?.id,
           let match = specs.first(where: { $0.id == currentID }) {
            return match
        }
        return specs.first(where: { $0.id == ViewSpec.defaultTodayFocus.id }) ?? specs.first
    }

    private func presentError(_ error: Error) {
        errorBannerMessage = String(describing: error)
    }

    private static func status(for action: FocalIntentRoute.TaskAction?) -> TaskStatus? {
        switch action {
        case .startDoing: return .doing
        case .block: return .blocked
        case .open, .toggleDone, .none: return nil
        }
    }
}
