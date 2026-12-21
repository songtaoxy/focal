import Foundation
import FocalCore

/// Snapshot returned after idempotently initializing a workspace's `views/` presets and `inbox.md`.
public struct SpaceWorkspaceInitResult: Sendable, Equatable {
    public let initialization: WorkspaceInitializationResult
    public let viewSpecs: [ViewSpec]
    public let viewIssues: [ViewSpecLoadIssue]
    public let usedFallbackViews: Bool
    public let indexedFileCount: Int

    public init(
        initialization: WorkspaceInitializationResult,
        viewSpecs: [ViewSpec],
        viewIssues: [ViewSpecLoadIssue],
        usedFallbackViews: Bool,
        indexedFileCount: Int
    ) {
        self.initialization = initialization
        self.viewSpecs = viewSpecs
        self.viewIssues = viewIssues
        self.usedFallbackViews = usedFallbackViews
        self.indexedFileCount = indexedFileCount
    }
}

extension SpaceSession {
    /// Idempotently creates missing `views/*.json` presets and `inbox.md`, then reloads views and reindexes.
    @discardableResult
    public func initializeWorkspace(
        presets: [ViewSpec] = ViewSpec.builtInDefaults
    ) async throws -> SpaceWorkspaceInitResult {
        let initResult = try FocalWorkspaceInitializer.initialize(at: repoRootURL, presets: presets)
        let presetResult = reloadViewPresets()
        let indexedCount = try await reindexAll()
        return SpaceWorkspaceInitResult(
            initialization: initResult,
            viewSpecs: presetResult.specs,
            viewIssues: presetResult.issues,
            usedFallbackViews: presetResult.usedFallback,
            indexedFileCount: indexedCount
        )
    }

    /// Reloads `views/*.json` presets and incrementally reindexes all markdown files.
    public func reloadViewsAndIndex() async throws -> SpaceOpenResult {
        let presetResult = reloadViewPresets()
        let indexedCount = try await reindexAll()
        return SpaceOpenResult(
            viewSpecs: presetResult.specs,
            viewIssues: presetResult.issues,
            indexedFileCount: indexedCount,
            usedFallbackViews: presetResult.usedFallback
        )
    }
}
