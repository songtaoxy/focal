#if os(macOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Outcome emitted when routing a quick capture through `VaultSyncCoordinator`.
enum FocalQuickCaptureOutcome: Sendable {
    case lightweightTodo(rowID: RowID)
    case markdownTask(relPath: String, result: MDToMTableIngestResult)
}

/// Outcome emitted when routing `NewTaskSheetView` creation through `VaultSyncCoordinator`.
enum FocalNewTaskOutcome: Sendable {
    case lightweightTodo(rowID: RowID)
    case markdownTask(anchorID: AnchorID)
}

/// Unified main-actor capture bridge routing QuickHUD, NewTaskSheet, DesktopClip,
/// and Path C inbox triage through a single shared `VaultSyncCoordinator` per vault.
@MainActor
final class FocalMacVaultCaptureBridge {
    static let shared = FocalMacVaultCaptureBridge()

    private var coordinatorsByVaultPath: [String: VaultSyncCoordinator] = [:]
    private var openingTasks: [String: Task<VaultSyncCoordinator, Error>] = [:]
    private weak var activeController: FocalMacMTableSessionController?

    private init() {}

    func bind(controller: FocalMacMTableSessionController) {
        activeController = controller
    }

    func unbind(controller: FocalMacMTableSessionController) {
        if activeController === controller {
            activeController = nil
        }
    }

    /// Returns the shared `VaultSyncCoordinator` for `vaultRootURL`, preventing split-brain `PackageStore` actors.
    func coordinator(for vaultRootURL: URL) async throws -> VaultSyncCoordinator {
        let stdURL = vaultRootURL.standardizedFileURL
        let key = stdURL.path
        if let existing = coordinatorsByVaultPath[key] {
            return existing
        }
        if let inflight = openingTasks[key] {
            return try await inflight.value
        }
        let task = Task<VaultSyncCoordinator, Error> {
            try await VaultSyncCoordinator.open(vaultRootURL: stdURL)
        }
        openingTasks[key] = task
        do {
            let opened = try await task.value
            openingTasks.removeValue(forKey: key)
            coordinatorsByVaultPath[key] = opened
            return opened
        } catch {
            openingTasks.removeValue(forKey: key)
            throw error
        }
    }

    /// Replaces the cached `VaultSyncCoordinator` after a baseline compact advances disk generation.
    func reopenCoordinator(for vaultRootURL: URL) async throws -> VaultSyncCoordinator {
        let stdURL = vaultRootURL.standardizedFileURL
        let key = stdURL.path
        openingTasks.removeValue(forKey: key)
        let reopened = try await VaultSyncCoordinator.open(vaultRootURL: stdURL)
        coordinatorsByVaultPath[key] = reopened
        return reopened
    }

    /// Returns `true` when input represents a pure single-line todo requiring no `.md` file.
    static func isPureOneLineTodo(text: String, bodyMarkdown: String = "") -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedText.isEmpty && trimmedBody.isEmpty && !trimmedText.contains(where: \.isNewline)
    }

    /// Returns `true` when a `NewTaskSheetView` draft maps losslessly into `focal.mtable` without a `.md` file.
    static func canStoreLightweight(draft: TaskCreateDraft, managementPatch: TaskManagementPatch) -> Bool {
        guard draft.bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        let hasTags = draft.tags.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if hasTags { return false }
        let hasFileOnlyMgmt = managementPatch.newCode != nil
            || managementPatch.newType != nil
            || managementPatch.newOwner != nil
            || managementPatch.newMilestone != nil
            || managementPatch.newSummary != nil
            || managementPatch.newRisk != nil
        return !hasFileOnlyMgmt
    }

    static func buildExtraCells(draft: TaskCreateDraft, managementPatch: TaskManagementPatch) -> [ColumnID: String?] {
        var cells: [ColumnID: String?] = [:]
        if let priority = draft.priority {
            cells[FocalMTableColumns.priority] = priority.rawValue
        }
        if let due = draft.due?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
            cells[FocalMTableColumns.due] = due
        }
        if let est = draft.estimatedMinutes {
            cells[FocalMTableColumns.estMin] = String(est)
        }
        if let project = draft.projectPath?.trimmingCharacters(in: .whitespacesAndNewlines), !project.isEmpty {
            cells[FocalMTableColumns.projectRef] = project
        }
        if let parent = draft.parentAnchorID {
            cells[FocalMTableColumns.parentID] = parent.rawValue
        }
        if let progress = managementPatch.newProgress {
            cells[FocalMTableColumns.progress] = String(max(0, min(100, progress)))
        }
        if let start = managementPatch.newStart?.trimmingCharacters(in: .whitespacesAndNewlines), !start.isEmpty {
            cells[FocalMTableColumns.start] = start
        }
        return cells
    }

    /// Routes QuickHUD submission: single-line todo -> `insertLightweightTodo` (0 `.md`),
    /// multi-line note -> Path C `.md` file + immediate `ingestMarkdown(at:)`.
    @discardableResult
    func captureQuickTodo(
        text: String,
        vaultRootURL: URL,
        source: String = "quick-hud"
    ) async throws -> FocalQuickCaptureOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "FocalMacVaultCaptureBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "待办内容不能为空"])
        }
        let coord = try await coordinator(for: vaultRootURL)
        if Self.isPureOneLineTodo(text: trimmed) {
            let rowID = try await coord.insertLightweightTodo(title: trimmed, status: "todo")
            await notifyController(vaultRootURL: vaultRootURL, rowID: rowID, note: "QuickHUD 已新增轻量待办（0 .md）")
            return .lightweightTodo(rowID: rowID)
        }

        let lines = trimmed.components(separatedBy: .newlines)
        let title = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? lines[0].trimmingCharacters(in: .whitespacesAndNewlines)
            : "快速捕获"
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = TaskFileRepository(repoRoot: vaultRootURL.standardizedFileURL)
        let doc = try repo.createTask(
            title: title,
            projectPath: "inbox",
            status: .todo,
            bodyMarkdown: body,
            timestamp: ISO8601DateFormatter().string(from: Date())
        )
        let fileURL = vaultRootURL.standardizedFileURL.appendingPathComponent(doc.filePath)
        let result = try await coord.ingestMarkdown(at: fileURL)
        await notifyController(vaultRootURL: vaultRootURL, rowID: nil, note: "QuickHUD 已创建并纳管 \(doc.filePath)")
        _ = source
        return .markdownTask(relPath: doc.filePath, result: result)
    }

    /// Routes `NewTaskSheetView` submission: pure metadata todo -> `insertLightweightTodo` (0 `.md`),
    /// body/extended metadata -> Path C `.md` creation followed by `ingestMarkdown(at:)`.
    func createTaskFromSheet(
        draft: TaskCreateDraft,
        managementPatch: TaskManagementPatch,
        vaultRootURL: URL,
        coordinator appCoordinator: AppCoordinator
    ) async throws -> FocalNewTaskOutcome? {
        if Self.canStoreLightweight(draft: draft, managementPatch: managementPatch) {
            let coord = try await coordinator(for: vaultRootURL)
            let extra = Self.buildExtraCells(draft: draft, managementPatch: managementPatch)
            let rowID = try await coord.insertLightweightTodo(
                title: draft.title,
                status: draft.status.rawValue,
                extraCells: extra
            )
            await notifyController(vaultRootURL: vaultRootURL, rowID: rowID, note: "已新增轻量任务（0 .md）")
            return .lightweightTodo(rowID: rowID)
        }

        guard let anchorID = await appCoordinator.createTask(draft) else {
            return nil
        }
        if !managementPatch.isEmpty {
            _ = await appCoordinator.updateTaskManagement(anchorID: anchorID, patch: managementPatch)
        }
        if let fileURL = resolveTaskMarkdownURL(anchorID: anchorID, vaultRootURL: vaultRootURL, coordinator: appCoordinator) {
            _ = try? await ingestMarkdown(at: fileURL, vaultRootURL: vaultRootURL, note: "新建任务已同步至 focal.mtable")
        }
        return .markdownTask(anchorID: anchorID)
    }

    /// Ingests a single `.md` file into the shared `VaultSyncCoordinator` and refreshes the active table controller.
    @discardableResult
    func ingestMarkdown(
        at fileURL: URL,
        vaultRootURL: URL,
        note: String = "已同步 .md 至 focal.mtable"
    ) async throws -> MDToMTableIngestResult {
        let stdVault = vaultRootURL.standardizedFileURL
        let stdFile = fileURL.standardizedFileURL
        let coord = try await coordinator(for: stdVault)
        let result = try await coord.ingestMarkdown(at: stdFile)
        await notifyController(vaultRootURL: stdVault, rowID: nil, note: note)
        return result
    }

    /// Synchronizes a newly saved desktop clip (and optional mirrored inbox task `.md`) into `focal.mtable`.
    func ingestDesktopClip(
        result: DesktopClipSaveResult,
        vaultRootURL: URL,
        coordinator appCoordinator: AppCoordinator
    ) async {
        let stdVault = vaultRootURL.standardizedFileURL
        let clipURL = URL(fileURLWithPath: result.outcome.fullPath).standardizedFileURL
        _ = try? await ingestMarkdown(at: clipURL, vaultRootURL: stdVault, note: "剪藏已同步至 focal.mtable")
        if let anchorID = result.inboxAnchorID,
           let taskURL = resolveTaskMarkdownURL(anchorID: anchorID, vaultRootURL: stdVault, coordinator: appCoordinator) {
            _ = try? await ingestMarkdown(at: taskURL, vaultRootURL: stdVault, note: "剪藏收件箱待办已同步至 focal.mtable")
        }
    }

    private func resolveTaskMarkdownURL(
        anchorID: AnchorID,
        vaultRootURL: URL,
        coordinator appCoordinator: AppCoordinator
    ) -> URL? {
        let stdVault = vaultRootURL.standardizedFileURL
        if let path = appCoordinator.taskNode(for: anchorID)?.projectPath,
           path.lowercased().hasSuffix(".md") {
            let candidate = stdVault.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let repo = TaskFileRepository(repoRoot: stdVault)
        if let doc = repo.scanRepository().taskFiles.first(where: { $0.anchorID == anchorID }) {
            return stdVault.appendingPathComponent(doc.filePath)
        }
        return nil
    }

    private func notifyController(vaultRootURL: URL, rowID: RowID?, note: String) async {
        guard let controller = activeController,
              controller.activeVaultRootURL?.standardizedFileURL == vaultRootURL.standardizedFileURL else {
            return
        }
        await controller.refreshFromBridge(rowID: rowID, note: note)
    }
}
#endif
