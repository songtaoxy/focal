#if os(macOS)
import AppKit
import Carbon
import FocalCore
import Foundation

/// Captures the frontmost app selection on `@MainActor` pasteboard access with lossless
/// double-buffering (`⌘C` + restore), direct copy-trigger reads, AX fallback, and `ClipAppAdapters`.
@MainActor
final class DesktopClipCaptureService {
    private struct PasteboardPayload: Sendable {
        var html: String?
        var rtfData: Data?
        var plainText: String?
        var didCopyChange: Bool

        var hasContent: Bool {
            if let plainText, !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
            if let html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
            return rtfData != nil
        }
    }

    func captureCurrentContext(
        trigger: DesktopClipTriggerKind = .hotkey
    ) async -> (result: DesktopClipCaptureResult, previousApp: NSRunningApplication?) {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Desktop"
        let bundleId = frontApp?.bundleIdentifier ?? ""
        let pid = frontApp?.processIdentifier ?? 0
        let isSelf = bundleId == Bundle.main.bundleIdentifier

        let hasAx = DesktopClipAXReader.hasAccessibilityPermission(prompt: false)
        let axTask: Task<DesktopClipAXInfo, Never>?
        if isSelf {
            axTask = nil
        } else {
            axTask = Task.detached(priority: .userInitiated) {
                DesktopClipAXReader.readAccessibilityInfo(pid: pid, bundleId: bundleId, hasPermission: hasAx)
            }
        }

        let pbPayload: PasteboardPayload
        if isSelf || trigger == .clipboardPopover {
            pbPayload = readCurrentPasteboardOnly()
        } else {
            if trigger == .hotkey {
                await waitForModifierKeysRelease(timeout: 0.22)
            }
            pbPayload = await captureViaSimulatedCopy()
        }

        let axInfo: DesktopClipAXInfo
        if let axTask {
            axInfo = await axTask.value
        } else {
            axInfo = DesktopClipAXInfo()
        }

        var effectivePayload = pbPayload
        if !effectivePayload.hasContent,
           (axInfo.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            let current = readCurrentPasteboardOnly()
            if current.hasContent {
                effectivePayload = current
            }
        }

        var html = effectivePayload.html
        if html == nil, let rtf = effectivePayload.rtfData {
            html = DesktopClipAXReader.rtfDataToHtml(rtf)
        }

        var rawPlain = effectivePayload.plainText ?? ""
        var usedAxFallback = false
        if rawPlain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let axSel = axInfo.selectedText,
           !axSel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawPlain = axSel
            usedAxFallback = true
        }

        let selectionType = ClipContextExtractor.classifySelection(rawPlain)
        var sentenceContext = ""
        if selectionType == .word, !rawPlain.isEmpty,
           let surrounding = axInfo.surroundingText, !surrounding.isEmpty {
            sentenceContext = ClipContextExtractor.extractSentenceContext(
                fullText: surrounding,
                selectedText: rawPlain,
                selectedRangeLocation: axInfo.selectedRangeLocation
            )
        }

        let detected = ClipAppAdapters.detectAdapter(appName: appName, bundleId: bundleId)
        let siteFromURL = Self.extractHost(from: axInfo.documentUrl)
        let sourceMeta = ClipSourceMeta(
            sourceType: "desktop",
            sourceApp: appName,
            sourceBundleId: bundleId,
            windowTitle: axInfo.windowTitle,
            site: siteFromURL ?? detected.site,
            sourceUrl: axInfo.documentUrl
        )

        let adapted = ClipAppAdapters.adaptContent(
            html: html,
            plainText: rawPlain,
            sourceMeta: sourceMeta,
            selectionType: selectionType
        )

        let result = DesktopClipCaptureResult(
            sourceMeta: sourceMeta,
            adapterKind: adapted.adapterKind,
            selectionType: selectionType,
            markdownExcerpt: adapted.markdownExcerpt,
            plainTextExcerpt: adapted.plainTextExcerpt,
            sentenceContext: sentenceContext,
            inferredLanguage: adapted.inferredLanguage,
            hasAccessibilityPermission: hasAx,
            usedAxFallback: usedAxFallback
        )
        return (result, isSelf ? nil : frontApp)
    }

    private func readCurrentPasteboardOnly() -> PasteboardPayload {
        let pb = NSPasteboard.general
        let html = pb.string(forType: .html)
        let rtf = pb.data(forType: .rtf)
        let plain = pb.string(forType: .string)
        return PasteboardPayload(html: html, rtfData: rtf, plainText: plain, didCopyChange: false)
    }

    private func waitForModifierKeysRelease(timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        let relevant: CGEventFlags = [.maskAlternate, .maskShift, .maskControl]
        while Date() < deadline {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection(relevant).isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    private func captureViaSimulatedCopy() async -> PasteboardPayload {
        let pb = NSPasteboard.general
        let snapshot = DesktopClipPasteboardSnapshot.capture(from: pb)
        let beforeCount = pb.changeCount

        await Self.postCommandC()

        let deadline = Date().addingTimeInterval(0.42)
        var changed = false
        while Date() < deadline {
            if pb.changeCount != beforeCount {
                changed = true
                break
            }
            try? await Task.sleep(nanoseconds: 12_000_000)
        }

        if changed {
            let payload = PasteboardPayload(
                html: pb.string(forType: .html),
                rtfData: pb.data(forType: .rtf),
                plainText: pb.string(forType: .string),
                didCopyChange: true
            )
            snapshot.restore(to: pb)
            return payload
        }
        return PasteboardPayload(html: nil, rtfData: nil, plainText: nil, didCopyChange: false)
    }

    private static func postCommandC() async {
        let source = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 12_000_000)
        keyUp.post(tap: .cghidEventTap)
    }

    private static func extractHost(from urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
#endif
