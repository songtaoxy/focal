#if os(iOS)
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

/// Coordinates post-clip incremental ingestion and zero-empty-`.md` todo insertion into `iOSFocalMTableSession`.
@MainActor
enum iOSClipMTableBridge {
    /// Returns `true` when `text` is a single-line short todo with no body Markdown.
    static func isPureShortTodo(text: String, bodyMarkdown: String = "") -> Bool {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedText.isEmpty && trimmedBody.isEmpty && !trimmedText.contains(where: \.isNewline)
    }

    /// Incrementally absorbs a saved clip `.md` into `focal.mtable` when inside the active vault,
    /// or inserts a lightweight todo (no redundant inbox `.md`) when `alsoCreateInboxTask` is requested.
    /// Returns `true` when handled by an active `iOSFocalMTableSession`.
    static func ingestSavedClip(
        outcome: ClipSaveOutcome,
        request: ClipDraftRequest,
        alsoCreateInboxTask: Bool,
        mtableSession: iOSFocalMTableSession?
    ) async -> Bool {
        guard let session = mtableSession,
              let syncCoordinator = session.activeCoordinator,
              let vaultRootURL = session.activeVaultRootURL else {
            return false
        }

        let clipURL = URL(fileURLWithPath: outcome.fullPath).standardizedFileURL
        if isInsideVault(fileURL: clipURL, vaultRootURL: vaultRootURL) {
            _ = try? await syncCoordinator.ingestMarkdown(at: clipURL)
            await session.refreshOnForeground()
            return true
        }

        guard alsoCreateInboxTask else {
            return false
        }

        let rawTitle = outcome.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = request.activeExcerpt
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "剪藏待办"
        let title = rawTitle.isEmpty ? fallbackTitle : rawTitle
        let extraCells: [ColumnID: String?] = [
            FocalMTableColumns.artifactPath: outcome.fullPath
        ]
        if (try? await syncCoordinator.insertLightweightTodo(
            title: title,
            status: "todo",
            extraCells: extraCells
        )) != nil {
            await session.refreshOnForeground()
            return true
        }
        return false
    }

    /// Inserts a pure short todo directly into `focal.mtable` without creating an empty `.md` file.
    static func insertLightweightTodoIfPossible(
        title: String,
        mtableSession: iOSFocalMTableSession?
    ) async -> RowID? {
        guard let session = mtableSession, session.activeCoordinator != nil else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return await session.addLightweightTodo(title: trimmed)
    }

    private static func isInsideVault(fileURL: URL, vaultRootURL: URL) -> Bool {
        let rootPath = vaultRootURL.standardizedFileURL.path
        let normalizedRoot = rootPath.hasSuffix("/") ? rootPath : "\(rootPath)/"
        return fileURL.path.hasPrefix(normalizedRoot)
    }
}
#endif
