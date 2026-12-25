import FocalCore
import Foundation

/// Outcome of persisting a desktop clip into ClipVault and optionally creating an Inbox task.
public struct DesktopClipSaveResult: Equatable, Sendable {
    public let outcome: ClipSaveOutcome
    public let inboxAnchorID: AnchorID?

    public init(outcome: ClipSaveOutcome, inboxAnchorID: AnchorID?) {
        self.outcome = outcome
        self.inboxAnchorID = inboxAnchorID
    }
}

/// Shared coordinator integration points for the independent macOS Desktop Clip subsystem.
public extension AppCoordinator {
    /// Saves a desktop clip via `ClipVaultService`, optionally mirrors it to Focal Inbox,
    /// and refreshes the shared Clip Vault list so the main window stays in sync.
    func saveDesktopClip(
        _ request: ClipDraftRequest,
        alsoCreateInboxTask: Bool,
        allowDuplicateOverride: Bool = false
    ) async throws -> DesktopClipSaveResult {
        let outcome = try await ClipVaultService.shared.saveClip(
            request,
            allowDuplicateOverride: allowDuplicateOverride
        )
        let inboxAnchorID: AnchorID?
        if alsoCreateInboxTask {
            inboxAnchorID = await createInboxTaskFromClip(
                outcome: outcome,
                excerpt: request.activeExcerpt,
                thought: request.thought,
                tagsRaw: request.tags,
                sourceURL: request.sourceUrl
            )
        } else {
            inboxAnchorID = nil
        }
        await refreshClipVault()
        return DesktopClipSaveResult(outcome: outcome, inboxAnchorID: inboxAnchorID)
    }

    /// Switches the main workspace to the Clip Vault browser and reloads its entries.
    func openSavedClipInVault() async {
        await selectClipVault()
    }
}
