#if os(macOS)
import AppKit
import FocalCore
import Foundation
import SwiftUI

/// View model backing `DesktopClipPanelView`, bridging captured desktop context,
/// dual Markdown/Plain buffers, live target-path preview, deduplication warnings,
/// and persistence through `AppCoordinator`.
@MainActor
final class DesktopClipViewModel: ObservableObject {
    @Published var thought: String = ""
    @Published var title: String = ""
    @Published var tags: String = ""
    @Published var sourceUrl: String = ""
    @Published var slugOverride: String = ""
    @Published var formatMode: ClipFormatMode = .markdown {
        didSet { refreshTargetPathPreview() }
    }
    @Published var markdownExcerpt: String = "" {
        didSet { refreshTargetPathPreview() }
    }
    @Published var plainTextExcerpt: String = "" {
        didSet { refreshTargetPathPreview() }
    }
    @Published var includeContext: Bool = true
    @Published var contextText: String = ""
    @Published var dirMode: ClipDirectoryMode = .flat {
        didSet { refreshTargetPathPreview() }
    }
    @Published var quoteExcerpt: Bool = false
    @Published var alsoCreateInboxTask: Bool = false

    @Published private(set) var sourceApp: String = ""
    @Published private(set) var sourceBundleId: String = ""
    @Published private(set) var sourceTitle: String = ""
    @Published private(set) var site: String = "desktop"
    @Published private(set) var adapterKind: ClipAppAdapterKind = .general
    @Published private(set) var hasAccessibilityPermission: Bool = false
    @Published private(set) var targetPathPreview: String = ""
    @Published private(set) var duplicateWarning: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var savedStatusMessage: String?
    @Published private(set) var isSaving: Bool = false
    @Published private(set) var keepOpenAfterSave: Bool = false

    private let coordinator: AppCoordinator
    private let onRequestAccessibility: () -> Void
    private let onClipSaved: ((DesktopClipSaveResult) -> Void)?
    private var capturedAt: Date = Date()
    private var lastSavedOutcome: ClipSaveOutcome?
    private var previewTask: Task<Void, Never>?

    init(
        coordinator: AppCoordinator,
        onRequestAccessibility: @escaping () -> Void,
        onClipSaved: ((DesktopClipSaveResult) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.onRequestAccessibility = onRequestAccessibility
        self.onClipSaved = onClipSaved
    }

    var adapterBadgeTitle: String {
        switch adapterKind {
        case .aiChat: return "AI 对话"
        case .codeEditor: return "代码"
        case .terminal: return "终端"
        case .general: return "通用"
        }
    }

    var activeExcerptBinding: Binding<String> {
        Binding(
            get: { [weak self] in
                guard let self else { return "" }
                return self.formatMode == .markdown ? self.markdownExcerpt : self.plainTextExcerpt
            },
            set: { [weak self] newValue in
                guard let self else { return }
                if self.formatMode == .markdown {
                    self.markdownExcerpt = newValue
                } else {
                    self.plainTextExcerpt = newValue
                }
            }
        )
    }

    func apply(capture: DesktopClipCaptureResult, settings: ClipSettings) {
        capturedAt = Date()
        thought = ""
        title = ""
        slugOverride = ""
        tags = settings.defaultTags
        sourceUrl = capture.sourceMeta.sourceUrl
        sourceApp = capture.sourceMeta.sourceApp
        sourceBundleId = capture.sourceMeta.sourceBundleId
        sourceTitle = capture.sourceMeta.windowTitle
        site = capture.sourceMeta.site.isEmpty ? "desktop" : capture.sourceMeta.site
        adapterKind = capture.adapterKind
        markdownExcerpt = capture.markdownExcerpt
        plainTextExcerpt = capture.plainTextExcerpt
        contextText = capture.sentenceContext
        hasAccessibilityPermission = capture.hasAccessibilityPermission

        formatMode = settings.preferredFormat
        dirMode = settings.dirMode
        quoteExcerpt = settings.quoteExcerpt
        includeContext = settings.includeContext
        alsoCreateInboxTask = settings.alsoCreateInboxTask

        duplicateWarning = nil
        errorMessage = nil
        savedStatusMessage = nil
        isSaving = false
        keepOpenAfterSave = false
        lastSavedOutcome = nil
        refreshTargetPathPreview()
    }

    func updateAccessibilityPermission(_ granted: Bool) {
        hasAccessibilityPermission = granted
    }

    func requestAccessibilityPermission() {
        onRequestAccessibility()
    }

    func refreshTargetPathPreview() {
        let request = buildDraftRequest()
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            let preview = await ClipVaultService.shared.previewTargetRelativePath(for: request)
            guard !Task.isCancelled else { return }
            self?.targetPathPreview = preview
        }
    }

    @discardableResult
    func save(allowDuplicateOverride: Bool) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        duplicateWarning = nil
        errorMessage = nil
        savedStatusMessage = nil
        defer { isSaving = false }

        let request = buildDraftRequest()
        do {
            let result = try await coordinator.saveDesktopClip(
                request,
                alsoCreateInboxTask: alsoCreateInboxTask,
                allowDuplicateOverride: allowDuplicateOverride
            )
            lastSavedOutcome = result.outcome
            onClipSaved?(result)
            targetPathPreview = result.outcome.relativePath
            if result.inboxAnchorID != nil {
                savedStatusMessage = "已保存至 \(result.outcome.relativePath)，并同步创建收件箱待办"
            } else {
                savedStatusMessage = "已保存至 \(result.outcome.relativePath)"
            }
            keepOpenAfterSave = false
            return true
        } catch let error as ClipVaultServiceError {
            switch error {
            case .duplicateDetected(let match):
                duplicateWarning = "\(match.kind.reasonDescription)：\(match.entry.relativePath)"
            case .emptyExcerpt:
                errorMessage = error.errorDescription
            }
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func copyMarkdownToPasteboard() {
        let request = buildDraftRequest()
        let excerpt = request.activeExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !excerpt.isEmpty else {
            errorMessage = ClipVaultServiceError.emptyExcerpt.errorDescription
            return
        }
        let payload = ClipMarkdownPayload(
            title: ClipMarkdownBuilder.deriveTitle(
                title: request.title,
                excerpt: excerpt,
                sourceTitle: request.sourceTitle
            ),
            createdAt: request.createdAt,
            sourceUrl: request.sourceUrl,
            sourceTitle: request.sourceTitle,
            site: request.site,
            selectionType: ClipSelectionType.classify(excerpt),
            content: excerpt,
            context: request.contextText,
            includeContext: request.includeContext,
            thought: request.thought,
            tags: request.tags,
            quoteExcerpt: request.quoteExcerpt,
            sourceType: "desktop",
            sourceApp: request.sourceApp,
            sourceBundleId: request.sourceBundleId
        )
        let markdown = ClipMarkdownBuilder.buildDocument(payload)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(markdown, forType: .string)
        NotificationCenter.default.post(name: DesktopClipCoordinator.didWritePasteboardNotification, object: nil)
        errorMessage = nil
        savedStatusMessage = "已复制完整 Markdown 到剪贴板"
    }

    func revealSavedInFinder() {
        guard let fullPath = lastSavedOutcome?.fullPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: fullPath)])
    }

    func openSavedInFocal() {
        NSApp.activate(ignoringOtherApps: true)
        Task {
            await coordinator.openSavedClipInVault()
        }
    }

    private func buildDraftRequest() -> ClipDraftRequest {
        ClipDraftRequest(
            title: title,
            markdownExcerpt: markdownExcerpt,
            plainTextExcerpt: plainTextExcerpt,
            formatMode: formatMode,
            thought: thought,
            tags: tags,
            sourceUrl: sourceUrl,
            sourceTitle: sourceTitle,
            sourceApp: sourceApp,
            sourceBundleId: sourceBundleId,
            site: site,
            dirMode: dirMode,
            quoteExcerpt: quoteExcerpt,
            includeContext: includeContext,
            contextText: contextText,
            slugOverride: slugOverride,
            createdAt: capturedAt
        )
    }
}
#endif
