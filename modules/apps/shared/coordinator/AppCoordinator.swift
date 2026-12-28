import Combine
import Foundation
import FocalCore

/// Cross-platform `@MainActor` UI state coordinator strictly free of direct disk, DB, or network I/O.
/// All storage and filesystem operations execute inside `SpaceSession` and detached background tasks.
@MainActor
public final class AppCoordinator: ObservableObject {
    @Published public internal(set) var activeSession: SpaceSession?
    @Published public internal(set) var activeSpace: SpaceDescriptor?
    @Published public internal(set) var viewPresets: [ViewSpec]
    @Published public internal(set) var viewLoadIssues: [ViewSpecLoadIssue] = []
    @Published public internal(set) var selectedViewSpec: ViewSpec?
    @Published public internal(set) var snapshot: TaskGridSnapshot?
    @Published public internal(set) var analyticsReport: WorkspaceAnalyticsReport?
    @Published public internal(set) var isAnalyticsSelected: Bool = false
    @Published public internal(set) var activeAnalyticsFilter: AnalyticsDrilldownFilter? = nil
    @Published public internal(set) var isClipVaultSelected: Bool = false
    @Published public internal(set) var clipVaultLocation: ResolvedClipStorageLocation?
    @Published public internal(set) var clipVaultItems: [ClipVaultItem] = []
    @Published public var selectedClipVaultItem: ClipVaultItem?
    @Published public internal(set) var clipVaultPendingCount: Int = 0
    @Published public internal(set) var clipVaultLoading: Bool = false
    @Published public internal(set) var clipVaultLastConvertedAnchor: AnchorID?
    @Published public internal(set) var clipVaultLastConvertedTitle: String?
    @Published public internal(set) var searchResults: [TaskNode]?
    @Published public internal(set) var activeSearchQuery: String = ""
    @Published public internal(set) var includePrivate: Bool = true
    @Published public internal(set) var undoState: ByteUndoState = .empty
    @Published public internal(set) var isLoading: Bool = false
    @Published public internal(set) var errorBannerMessage: String?
    @Published public internal(set) var highlightedTaskAnchor: AnchorID?
    @Published public internal(set) var pendingCaptureDraft: String?
    @Published public internal(set) var pendingClipRoute: FocalClipRouteRequest?
    @Published public internal(set) var registeredSpaces: [SpaceDescriptor] = []
    @Published public internal(set) var registeredVaults: [VaultDescriptor] = []
    @Published public internal(set) var activeVault: VaultDescriptor?
    @Published public internal(set) var vaultMountStates: [String: VaultMountBookmarkState] = [:]
    @Published public internal(set) var vaultFilterConfig: VaultFilterConfig = .defaultGlobal
    @Published public internal(set) var vaultClipRecords: [TaskFileDocument] = []
    @Published public internal(set) var vaultDiagnostics: [String] = []
    @Published public internal(set) var backgroundSpaceChanges: [SpaceRegistryChangeEvent] = []
    @Published public internal(set) var activeTimerAnchor: AnchorID?
    @Published public internal(set) var activeTimerEndsAt: Date?
    @Published public internal(set) var editingTaskAnchor: AnchorID?
    @Published public internal(set) var selectedProjectPath: String?
    @Published public internal(set) var cachedProjectHierarchy: [ProjectHierarchyNode] = []
    @Published public var isCreateTaskPresented: Bool = false
    @Published public var createTaskDefaultProjectPath: String?
    @Published public var createTaskDefaultParentAnchorID: AnchorID?
    @Published public var createProjectParentPath: String?
    @Published public var isCreateProjectPresented: Bool = false
    @Published public internal(set) var hasLegacyInboxFile: Bool = false
    var spaceRegistry: SpaceRegistry?
    var notificationScheduler: (any FocalNotificationSchedulerPort)?

    public var canUndo: Bool { undoState.canUndo }
    public var canRedo: Bool { undoState.canRedo }
    public var returnToAnalyticsAvailable: Bool { activeAnalyticsFilter != nil }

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
            let normalizedSpecs = ensureAllTasksPreset(in: opened.openResult.viewSpecs)
            viewPresets = normalizedSpecs
            viewLoadIssues = opened.openResult.viewIssues
            selectedViewSpec = resolvePreferredView(from: normalizedSpecs)
            await refreshActiveView()
            await refreshUndoState()
            await refreshClipVault()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    /// Closes the active session and clears derived UI snapshots.
    public func closeActiveSpace() async {
        if let session = activeSession { await session.close() }
        activeSession = nil; activeSpace = nil; snapshot = nil
        analyticsReport = nil; isAnalyticsSelected = false; activeAnalyticsFilter = nil; isClipVaultSelected = false; selectedClipVaultItem = nil; cachedProjectHierarchy = []; selectedProjectPath = nil
        searchResults = nil; activeSearchQuery = ""
        undoState = .empty; highlightedTaskAnchor = nil
    }

    public func selectView(_ spec: ViewSpec) async {
        isAnalyticsSelected = false; activeAnalyticsFilter = nil; isClipVaultSelected = false; selectedProjectPath = nil; selectedViewSpec = spec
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
        guard let session = activeSession else {
            snapshot = nil; analyticsReport = nil; cachedProjectHierarchy = []; return
        }
        if let spec = selectedViewSpec {
            do { snapshot = try await session.applyView(spec, includePrivate: includePrivate).grid }
            catch { presentError(error) }
        } else if selectedProjectPath != nil {
            do { snapshot = try await session.applyView(.defaultAllTasks, includePrivate: includePrivate).grid }
            catch { presentError(error) }
        } else { snapshot = nil }
        await refreshProjectHierarchy()
        await refreshAnalytics()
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
        isAnalyticsSelected = false
        isClipVaultSelected = false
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

    func handleSessionChange(_ event: SpaceSessionChangeEvent) async {
        guard let session = activeSession else { return }
        if event.viewPresetsReloaded {
            let specs = ensureAllTasksPreset(in: await session.currentViewSpecs())
            viewPresets = specs
            viewLoadIssues = await session.currentViewIssues()
            if !isAnalyticsSelected && !isClipVaultSelected && selectedProjectPath == nil {
                selectedViewSpec = resolvePreferredView(from: specs)
            }
        }
        await refreshActiveView()
        await refreshUndoState()
        if activeVault != nil { await refreshClipRecords() }
    }

    func refreshUndoState() async {
        guard let session = activeSession else { undoState = .empty; return }
        undoState = await session.undoState()
    }

    func ensureAllTasksPreset(in specs: [ViewSpec]) -> [ViewSpec] {
        guard !specs.contains(where: { $0.id == ViewSpec.defaultAllTasks.id }) else { return specs }
        return [ViewSpec.defaultAllTasks] + specs
    }

    func resolvePreferredView(from specs: [ViewSpec]) -> ViewSpec? {
        if let id = selectedViewSpec?.id, let match = specs.first(where: { $0.id == id }) { return match }
        return specs.first(where: { $0.id == ViewSpec.defaultTodayFocus.id }) ?? specs.first
    }

    func presentError(_ error: Error) {
        errorBannerMessage = String(describing: error)
    }
}
