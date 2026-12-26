#if os(iOS)
import Combine
import FocalCore
import FocalDesign
import Foundation
import SwiftUI

/// Visual state of the floating iPhone clipboard-to-Markdown capsule.
enum iOSClipCapsulePhase: Equatable {
    case hidden
    case ready(changeCount: Int)
    case saving
    case saved(ClipSaveOutcome)
    case duplicate(ClipDuplicateMatch, ClipDraftRequest)
    case failed(String)
}

/// `@MainActor` controller driving the iPhone floating clip capsule and full composer sheet.
@MainActor
final class iOSClipCapsuleController: ObservableObject {
    @Published var phase: iOSClipCapsulePhase = .hidden
    @Published var isComposerPresented: Bool = false
    @Published var composerDraft: ClipDraftRequest = ClipDraftRequest(markdownExcerpt: "")
    @Published var settings: ClipSettings = ClipSettings()
    @Published var storageLocation: ResolvedClipStorageLocation?
    @Published var isReadingLiveActivityActive: Bool = false

    private let vaultService: ClipVaultService
    private weak var boundMTableSession: iOSFocalMTableSession?
    private var ignoredChangeCount: Int?
    private var dismissTask: Task<Void, Never>?

    init(vaultService: ClipVaultService = .shared, mtableSession: iOSFocalMTableSession? = nil) {
        self.vaultService = vaultService
        self.boundMTableSession = mtableSession
        Task { await reloadSettingsAndLocation() }
    }

    func attachMTableSession(_ session: iOSFocalMTableSession?) {
        boundMTableSession = session
    }

    func reloadSettingsAndLocation() async {
        settings = await vaultService.loadSettings()
        storageLocation = await vaultService.currentLocation()
        isReadingLiveActivityActive = FocalClipReadingSession.isActive
    }

    func handleWakeSignal(_ signal: PasteboardWakeSignal?) {
        guard settings.capsuleEnabled, let signal else { return }
        guard ignoredChangeCount != signal.changeCount else { return }
        cancelAutoDismiss()
        withAnimation(FocalSprings.snappy) {
            phase = .ready(changeCount: signal.changeCount)
        }
    }

    func dismissCapsule(wakeDetector: PasteboardWakeDetector? = nil) {
        if case .ready(let count) = phase {
            ignoredChangeCount = count
        }
        wakeDetector?.acknowledge()
        cancelAutoDismiss()
        withAnimation(FocalSprings.snappy) {
            phase = .hidden
        }
    }

    /// 1-tap capsule save: reads clipboard off-main-thread, converts HTML->MD, deduplicates, and writes to iCloud.
    func quickSaveFromClipboard(
        coordinator: AppCoordinator,
        wakeDetector: PasteboardWakeDetector? = nil,
        allowDuplicateOverride: Bool = false,
        mtableSession: iOSFocalMTableSession? = nil
    ) async {
        cancelAutoDismiss()
        withAnimation(FocalSprings.snappy) { phase = .saving }
        let snap = await iOSPasteboardExtractor.extractCurrent()
        guard !snap.isEmpty else {
            FocalHaptics.play(.warning)
            withAnimation(FocalSprings.snappy) { phase = .failed("剪贴板为空或无文本") }
            scheduleAutoDismiss(seconds: 3.2)
            return
        }

        let currentSettings = await vaultService.loadSettings()
        let req = ClipDraftRequest(
            markdownExcerpt: snap.markdownExcerpt, plainTextExcerpt: snap.plainTextExcerpt,
            formatMode: currentSettings.preferredFormat, tags: currentSettings.defaultTags,
            sourceUrl: snap.detectedURL, sourceApp: snap.detectedSite == "ios" ? "iPhone" : snap.detectedSite,
            site: snap.detectedSite, dirMode: currentSettings.dirMode,
            quoteExcerpt: currentSettings.quoteExcerpt, includeContext: currentSettings.includeContext,
            createdAt: snap.capturedAt
        )
        await executeSave(
            request: req, allowDuplicateOverride: allowDuplicateOverride,
            alsoCreateInboxTask: currentSettings.alsoCreateInboxTask,
            coordinator: coordinator, wakeDetector: wakeDetector, mtableSession: mtableSession
        )
    }

    func retryDuplicateSave(
        request: ClipDraftRequest,
        coordinator: AppCoordinator,
        wakeDetector: PasteboardWakeDetector? = nil,
        mtableSession: iOSFocalMTableSession? = nil
    ) async {
        let currentSettings = await vaultService.loadSettings()
        await executeSave(
            request: request, allowDuplicateOverride: true,
            alsoCreateInboxTask: currentSettings.alsoCreateInboxTask,
            coordinator: coordinator, wakeDetector: wakeDetector, mtableSession: mtableSession
        )
    }

    /// Opens the full composer sheet populated with the current pasteboard snapshot.
    func openComposerFromClipboard(wakeDetector: PasteboardWakeDetector? = nil) async {
        let snap = await iOSPasteboardExtractor.extractCurrent()
        let currentSettings = await vaultService.loadSettings()
        settings = currentSettings
        storageLocation = await vaultService.currentLocation()
        composerDraft = ClipDraftRequest(
            markdownExcerpt: snap.markdownExcerpt, plainTextExcerpt: snap.plainTextExcerpt,
            formatMode: currentSettings.preferredFormat, tags: currentSettings.defaultTags,
            sourceUrl: snap.detectedURL, sourceApp: snap.detectedSite == "ios" ? "iPhone" : snap.detectedSite,
            site: snap.detectedSite, dirMode: currentSettings.dirMode,
            quoteExcerpt: currentSettings.quoteExcerpt, includeContext: currentSettings.includeContext,
            createdAt: snap.capturedAt
        )
        wakeDetector?.acknowledge()
        withAnimation(FocalSprings.snappy) { phase = .hidden }
        isComposerPresented = true
    }

    /// Handles `focal://clip` deep links from Dynamic Island, Shortcuts, Back Tap, or Action Button.
    func handleDeepLinkRequest(
        _ routeReq: FocalClipRouteRequest,
        coordinator: AppCoordinator,
        wakeDetector: PasteboardWakeDetector? = nil,
        mtableSession: iOSFocalMTableSession? = nil
    ) async {
        let resolvedSession = mtableSession ?? boundMTableSession
        if let explicitText = routeReq.text, !explicitText.isEmpty {
            let trimmedURL = routeReq.sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if routeReq.quickSave, trimmedURL.isEmpty,
               iOSClipMTableBridge.isPureShortTodo(text: explicitText),
               await iOSClipMTableBridge.insertLightweightTodoIfPossible(
                   title: explicitText,
                   mtableSession: resolvedSession
               ) != nil {
                wakeDetector?.acknowledge()
                FocalHaptics.play(.statusDone)
                return
            }
            let currentSettings = await vaultService.loadSettings()
            let site = routeReq.sourceApp ?? iOSPasteboardExtractor.inferSiteName(from: routeReq.sourceURL ?? "")
            let draft = ClipDraftRequest(
                title: routeReq.title ?? "", markdownExcerpt: explicitText, plainTextExcerpt: explicitText,
                formatMode: currentSettings.preferredFormat, tags: currentSettings.defaultTags,
                sourceUrl: routeReq.sourceURL ?? "", sourceTitle: routeReq.title ?? "",
                sourceApp: routeReq.sourceApp ?? "iPhone", site: site.isEmpty ? "ios" : site,
                dirMode: currentSettings.dirMode, quoteExcerpt: currentSettings.quoteExcerpt,
                includeContext: currentSettings.includeContext
            )
            if routeReq.quickSave {
                await executeSave(
                    request: draft, allowDuplicateOverride: false,
                    alsoCreateInboxTask: currentSettings.alsoCreateInboxTask,
                    coordinator: coordinator, wakeDetector: wakeDetector, mtableSession: resolvedSession
                )
            } else {
                composerDraft = draft
                isComposerPresented = true
            }
            return
        }

        if routeReq.quickSave {
            await quickSaveFromClipboard(coordinator: coordinator, wakeDetector: wakeDetector, mtableSession: resolvedSession)
        } else {
            await openComposerFromClipboard(wakeDetector: wakeDetector)
        }
    }

    private func executeSave(
        request: ClipDraftRequest,
        allowDuplicateOverride: Bool,
        alsoCreateInboxTask: Bool,
        coordinator: AppCoordinator,
        wakeDetector: PasteboardWakeDetector?,
        mtableSession: iOSFocalMTableSession? = nil
    ) async {
        let resolvedSession = mtableSession ?? boundMTableSession
        do {
            let outcome = try await vaultService.saveClip(
                request,
                allowDuplicateOverride: allowDuplicateOverride
            )
            let handledByMTable = await iOSClipMTableBridge.ingestSavedClip(
                outcome: outcome,
                request: request,
                alsoCreateInboxTask: alsoCreateInboxTask,
                mtableSession: resolvedSession
            )
            if alsoCreateInboxTask && !handledByMTable {
                _ = await coordinator.createInboxTaskFromClip(
                    outcome: outcome, excerpt: request.activeExcerpt, thought: request.thought,
                    tagsRaw: request.tags, sourceURL: request.sourceUrl
                )
            }
            ignoredChangeCount = UIPasteboard.general.changeCount
            wakeDetector?.acknowledge()
            FocalHaptics.play(.statusDone)
            await FocalClipReadingSession.recordSavedClip(filename: outcome.finalFilename)
            withAnimation(FocalSprings.snappy) {
                phase = .saved(outcome)
            }
            scheduleAutoDismiss(seconds: 4.5)
        } catch let err as ClipVaultServiceError {
            if case .duplicateDetected(let match) = err {
                FocalHaptics.play(.warning)
                withAnimation(FocalSprings.snappy) {
                    phase = .duplicate(match, request)
                }
            } else {
                FocalHaptics.play(.warning)
                withAnimation(FocalSprings.snappy) {
                    phase = .failed(err.localizedDescription)
                }
                scheduleAutoDismiss(seconds: 3.5)
            }
        } catch {
            FocalHaptics.play(.warning)
            withAnimation(FocalSprings.snappy) {
                phase = .failed(error.localizedDescription)
            }
            scheduleAutoDismiss(seconds: 3.5)
        }
    }

    private func scheduleAutoDismiss(seconds: Double) {
        cancelAutoDismiss()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(FocalSprings.gentle) {
                self.phase = .hidden
            }
        }
    }

    private func cancelAutoDismiss() {
        dismissTask?.cancel()
        dismissTask = nil
    }
}
#endif
