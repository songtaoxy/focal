#if os(macOS)
import AppKit
import Carbon
import FocalCore
import Foundation

/// Captures the frontmost app selection via lossless pasteboard double-buffering (`⌘C` + restore)
/// with AX fallback, browser tab URL extraction, and `ClipAppAdapters` cleanup.
@MainActor
final class DesktopClipCaptureService {
    private struct PasteboardPayload: Sendable {
        var html: String?
        var rtfData: Data?
        var plainText: String?
        var didCopyChange: Bool
    }

    func captureCurrentContext() async -> (result: DesktopClipCaptureResult, previousApp: NSRunningApplication?) {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName ?? "Desktop"
        let bundleId = frontApp?.bundleIdentifier ?? ""
        let pid = frontApp?.processIdentifier ?? 0
        let isSelf = bundleId == Bundle.main.bundleIdentifier

        let hasAx = DesktopClipAXReader.hasAccessibilityPermission(prompt: false)
        let axInfo: DesktopClipAXInfo
        if isSelf {
            axInfo = DesktopClipAXInfo()
        } else {
            axInfo = await Task.detached(priority: .userInitiated) {
                DesktopClipAXReader.readAccessibilityInfo(pid: pid, bundleId: bundleId, hasPermission: hasAx)
            }.value
        }

        let pbPayload: PasteboardPayload
        if isSelf {
            pbPayload = Self.readCurrentPasteboardOnly()
        } else {
            pbPayload = await Task.detached(priority: .userInitiated) {
                Self.waitForModifierKeysRelease(timeout: 0.22)
                return Self.captureViaSimulatedCopy()
            }.value
        }

        var html = pbPayload.html
        if html == nil, let rtf = pbPayload.rtfData {
            html = DesktopClipAXReader.rtfDataToHtml(rtf)
        }

        var rawPlain = pbPayload.plainText ?? ""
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

    private nonisolated static func readCurrentPasteboardOnly() -> PasteboardPayload {
        let pb = NSPasteboard.general
        let html = pb.string(forType: .html)
        let rtf = pb.data(forType: .rtf)
        let plain = pb.string(forType: .string)
        return PasteboardPayload(html: html, rtfData: rtf, plainText: plain, didCopyChange: false)
    }

    private nonisolated static func waitForModifierKeysRelease(timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let relevant: CGEventFlags = [.maskAlternate, .maskShift, .maskControl]
            if flags.intersection(relevant).isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.015)
        }
    }

    private nonisolated static func captureViaSimulatedCopy() -> PasteboardPayload {
        let pb = NSPasteboard.general
        let snapshot = DesktopClipPasteboardSnapshot.capture(from: pb)
        let beforeCount = pb.changeCount

        postCommandC()

        let deadline = Date().addingTimeInterval(0.38)
        var changed = false
        while Date() < deadline {
            if pb.changeCount != beforeCount {
                changed = true
                break
            }
            Thread.sleep(forTimeInterval: 0.012)
        }

        let payload: PasteboardPayload
        if changed {
            payload = PasteboardPayload(
                html: pb.string(forType: .html),
                rtfData: pb.data(forType: .rtf),
                plainText: pb.string(forType: .string),
                didCopyChange: true
            )
            snapshot.restore(to: pb)
        } else {
            payload = PasteboardPayload(html: nil, rtfData: nil, plainText: nil, didCopyChange: false)
        }
        return payload
    }

    private nonisolated static func postCommandC() {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private static func extractHost(from urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
#endif
