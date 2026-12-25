import FocalCore
import Foundation

/// Indexed Vault clip listing, one-click clip-to-task promotion, nearest-mount archiving,
/// and active Vault clip target synchronization on `AppCoordinator`.
@MainActor
public extension AppCoordinator {
    /// Fast indexed query against `record_kind = 'clip'` in the active Vault SQLite store.
    func refreshClipRecords(searchQuery: String? = nil, limit: Int = 200) async {
        guard let session = activeSession else {
            vaultClipRecords = []
            return
        }
        do {
            let records = try await session.fetchClipRecords(
                includePrivate: includePrivate,
                searchQuery: searchQuery,
                limit: limit
            )
            vaultClipRecords = records
            clipVaultPendingCount = records.filter { $0.archivedFrom == nil }.count
        } catch {
            presentError(error)
        }
    }

    /// One-click promotion of an indexed `clip: Y` Markdown file into a `task: Y` record.
    @discardableResult
    func promoteClipRecordToTask(_ clip: TaskFileDocument, defaultParentID: String? = nil) async -> AnchorID? {
        guard let session = activeSession else { return nil }
        do {
            let promoted = try await session.promoteVaultClipToTask(clip, defaultParentID: defaultParentID)
            clipVaultLastConvertedAnchor = promoted.anchorID
            clipVaultLastConvertedTitle = promoted.title
            await refreshClipRecords()
            await refreshActiveView()
            await refreshUndoState()
            return promoted.anchorID
        } catch {
            presentError(error)
            return nil
        }
    }

    @discardableResult
    func archiveClipRecord(_ clip: TaskFileDocument) async -> Bool {
        guard let session = activeSession else { return false }
        do {
            _ = try await session.archiveVaultClip(clip)
            await refreshClipRecords()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    func syncClipServiceTarget(for vault: VaultDescriptor, store: VaultRegistryStore) async {
        let routingVault = store.defaultVault() ?? vault
        guard let targetMount = store.clipTargetMount(for: routingVault), !targetMount.path.isEmpty else {
            await ClipVaultService.shared.clearActiveVaultClipTarget()
            return
        }
        let resolved = store.resolveMount(vaultID: routingVault.id, mount: targetMount)
        let mountURL = resolved.url ?? URL(fileURLWithPath: targetMount.path, isDirectory: true)
        ensureClipProjectMetadata(
            mountURL: mountURL,
            clipSubdirectory: routingVault.clipSubdirectory,
            mountID: targetMount.id
        )
        if let location = try? await ClipVaultService.shared.setActiveVaultClipTarget(
            vaultID: routingVault.id,
            mountID: targetMount.id,
            mountURL: mountURL,
            clipSubdirectory: routingVault.clipSubdirectory,
            isICloudBacked: targetMount.isICloudBacked,
            alreadyAccessing: true
        ) {
            clipVaultLocation = location
        }
    }

    /// Creates `<mount>/<clipSubdirectory>/focal_project.md` titled "摘录" if absent.
    func ensureClipProjectMetadata(
        mountURL: URL,
        clipSubdirectory: String,
        mountID: String
    ) {
        let normalized = ProjectNodeCodec.normalizeProjectPath(clipSubdirectory)
        guard !normalized.isEmpty else { return }
        let dirURL = mountURL.appendingPathComponent(normalized, isDirectory: true)
        let metaURL = dirURL.appendingPathComponent(ProjectNodeCodec.metaFileName, isDirectory: false)
        let fm = FileManager.default
        if fm.fileExists(atPath: metaURL.path) { return }
        try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let node = ProjectNode(
            projectPath: normalized,
            slug: (normalized as NSString).lastPathComponent,
            title: "摘录",
            status: "active",
            orderKey: "z9",
            icon: "doc.text.magnifyingglass",
            hasMetaFile: true,
            projectID: CrockfordBase32Generator().generate().rawValue,
            mountID: mountID
        )
        try? ProjectNodeCodec.serialize(node).write(to: metaURL, options: .atomic)
    }
}
