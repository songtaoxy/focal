#if os(iOS)
import Darwin
import FocalCore
import Foundation

/// Reason why `FocalClipShareExtension` bypassed heavy dedup scanning and wrote atomically to `tasks/`.
enum ClipShareFallbackReason: Equatable, Sendable {
    case lowMemory(availableMB: Int)
    case noVaultSession
    case saveFailed

    var noticeText: String {
        switch self {
        case .lowMemory(let mb):
            return "内存受限（剩余 \(mb)MB < 120MB），将原子投递至 tasks/，主 App 唤醒后自动纳管"
        case .noVaultSession:
            return "无主表会话，将原子投递至 App Group tasks/，主 App 唤醒后自动纳管"
        case .saveFailed:
            return "已切换轻量降级通道，将原子投递至 tasks/，主 App 唤醒后自动纳管"
        }
    }
}

/// Resolved execution strategy for `ClipShareViewController`.
enum ClipShareWriteMode: Equatable, Sendable {
    case normalVault
    case atomicFallback(reason: ClipShareFallbackReason)
}

/// Lightweight, zero-MTable fallback writer used by `FocalClipShareExtension` under `< 120MB` memory
/// pressure or when no active main-table/vault session is configured.
enum ClipShareAtomicFallback {
    static let lowMemoryThresholdBytes: UInt64 = 120 * 1024 * 1024

    static func availableMemoryBytes() -> UInt64 {
        UInt64(os_proc_available_memory())
    }

    static func resolveWriteMode(
        vaultService: ClipVaultService = .shared,
        availableBytes: UInt64 = availableMemoryBytes()
    ) async -> ClipShareWriteMode {
        if availableBytes > 0 && availableBytes < lowMemoryThresholdBytes {
            return .atomicFallback(reason: .lowMemory(availableMB: Int(availableBytes / (1024 * 1024))))
        }
        if await vaultService.activeVaultClipTarget() == nil {
            return .atomicFallback(reason: .noVaultSession)
        }
        return .normalVault
    }

    /// Atomically writes a canonical `clip: Y` (or promoted `task: Y`) `.md` into `<Vault>/tasks/`
    /// or `<AppGroup>/tasks/` without loading dedup history or scanning directory hashes.
    @discardableResult
    static func dropToTasksFolder(
        request: ClipDraftRequest,
        markAsTask: Bool,
        vaultService: ClipVaultService = .shared
    ) async throws -> String {
        let excerpt = request.activeExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty else {
            throw ClipVaultServiceError.emptyExcerpt
        }

        let resolvedTitle = ClipMarkdownBuilder.deriveTitle(
            title: request.title,
            excerpt: excerpt,
            sourceTitle: request.sourceTitle
        )
        let payload = ClipMarkdownPayload(
            title: resolvedTitle,
            createdAt: request.createdAt,
            sourceUrl: request.sourceUrl,
            sourceTitle: request.sourceTitle,
            site: request.site.isEmpty ? "ios-share" : request.site,
            selectionType: ClipSelectionType.classify(excerpt),
            content: excerpt,
            context: request.contextText,
            includeContext: request.includeContext,
            thought: request.thought,
            tags: request.tags,
            quoteExcerpt: request.quoteExcerpt,
            sourceType: "ios",
            sourceApp: request.sourceApp,
            sourceBundleId: request.sourceBundleId
        )
        let baseFilename = ClipMarkdownBuilder.buildBaseFilename(
            title: resolvedTitle,
            excerpt: excerpt,
            createdAt: request.createdAt,
            slugOverride: request.slugOverride
        )
        var document = ClipMarkdownBuilder.buildDocument(payload)
        if markAsTask,
           let promoted = try? TaskFrontmatterCodec.promoteClipToTask(
               data: Data(document.utf8),
               filePath: "tasks/\(baseFilename)"
           ),
           let promotedText = String(data: promoted.data, encoding: .utf8) {
            document = promotedText
        }

        let target = await resolveTargetRoot(vaultService: vaultService)
        let accessed = target.scopeURL.startAccessingSecurityScopedResource()
        defer { if accessed { target.scopeURL.stopAccessingSecurityScopedResource() } }

        let written = try ClipAtomicVaultWriter.saveMarkdown(
            rootURL: target.rootURL,
            subDirSegments: ["tasks"],
            filename: baseFilename,
            content: document,
            coordinateForICloud: target.isICloudBacked
        )
        return written.relativePath
    }

    static func promoteSavedClipIfNeeded(at fullPath: String) {
        let url = URL(fileURLWithPath: fullPath)
        guard let raw = try? Data(contentsOf: url),
              let promoted = try? TaskFrontmatterCodec.promoteClipToTask(data: raw, filePath: url.lastPathComponent) else {
            return
        }
        try? promoted.data.write(to: url, options: .atomic)
    }

    private static func resolveTargetRoot(
        vaultService: ClipVaultService
    ) async -> (rootURL: URL, scopeURL: URL, isICloudBacked: Bool) {
        if let active = await vaultService.resolveActiveVaultLocation() {
            return (active.scopeURL, active.scopeURL, active.location.kind.isICloudBacked)
        }
        if let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: ClipVaultLocationResolver.appGroupIdentifier
        ) {
            return (groupURL, groupURL, false)
        }
        let fallback = await vaultService.currentLocation()
        return (fallback.rootURL, fallback.rootURL, fallback.kind.isICloudBacked)
    }
}
#endif
