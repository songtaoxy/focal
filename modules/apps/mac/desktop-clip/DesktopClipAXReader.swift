#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

/// Accessibility and active browser tab metadata extracted from the frontmost macOS app.
struct DesktopClipAXInfo: Sendable {
    var windowTitle: String = ""
    var documentUrl: String = ""
    var selectedText: String?
    var surroundingText: String?
    var selectedRangeLocation: Int?
}

/// Thread-safe AXUIElement and timeout-bounded browser AppleScript reader for macOS desktop clipping.
enum DesktopClipAXReader: Sendable {
    private static let axTimeoutSeconds: Float = 0.45
    private static let appleScriptTimeoutSeconds: TimeInterval = 0.75
    private static let manualAxLock = NSLock()
    nonisolated(unsafe) private static var manualAxEnabledPIDs: Set<pid_t> = []

    private static let chromiumBundleIDs: Set<String> = [
        "com.google.antigravity", "com.todesktop.230313mzl4w4u92",
        "com.microsoft.vscode", "com.microsoft.vscodeinsiders",
        "com.anthropic.claudefordesktop", "com.google.chrome",
        "com.google.chrome.canary", "org.chromium.chromium",
        "com.brave.browser", "com.microsoft.edgemac",
        "company.thebrowser.browser", "com.vivaldi.vivaldi",
        "md.obsidian", "notion.id", "com.tinyspeck.slackmacgap",
        "com.hnc.discord", "com.linear", "com.figma.desktop",
    ]

    static func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: prompt as CFBoolean] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func isChromiumOrElectronApp(bundleId: String) -> Bool {
        let lower = bundleId.lowercased()
        guard !lower.isEmpty else { return false }
        if chromiumBundleIDs.contains(lower) { return true }
        return lower.contains("electron")
            || lower.contains("chromium")
            || lower.contains("antigravity")
            || lower.contains("vscode")
            || lower.hasPrefix("com.todesktop.")
    }

    static func readPassiveSelectedText(pid: pid_t, bundleId: String) -> String? {
        guard pid > 0, hasAccessibilityPermission(prompt: false) else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)
        enableManualAccessibilityIfNeeded(appElement, pid: pid, bundleId: bundleId)
        guard let focused = copyElementAttribute(appElement, attr: kAXFocusedUIElementAttribute) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(focused, axTimeoutSeconds)
        return copySelectedText(from: focused)
    }

    static func readAccessibilityInfo(pid: pid_t, bundleId: String, hasPermission: Bool) -> DesktopClipAXInfo {
        var info = DesktopClipAXInfo()
        if let browser = readBrowserTabInfo(bundleId: bundleId) {
            info.documentUrl = browser.url
            info.windowTitle = browser.title
        }
        guard pid > 0, hasPermission else { return info }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axTimeoutSeconds)
        enableManualAccessibilityIfNeeded(appElement, pid: pid, bundleId: bundleId)

        if let window = copyElementAttribute(appElement, attr: kAXFocusedWindowAttribute) {
            AXUIElementSetMessagingTimeout(window, axTimeoutSeconds)
            if info.windowTitle.isEmpty, let title = copyStringAttribute(window, attr: kAXTitleAttribute) {
                info.windowTitle = title
            }
            if info.documentUrl.isEmpty, let doc = copyStringAttribute(window, attr: kAXDocumentAttribute) {
                info.documentUrl = doc
            }
        }

        if let focused = copyElementAttribute(appElement, attr: kAXFocusedUIElementAttribute) {
            AXUIElementSetMessagingTimeout(focused, axTimeoutSeconds)
            info.selectedText = copySelectedText(from: focused)
            if let value = copyStringAttribute(focused, attr: kAXValueAttribute), value.count <= 40_000 {
                info.surroundingText = value
            }
            info.selectedRangeLocation = copySelectedRangeLocation(focused)
        }
        return info
    }

    static func rtfDataToHtml(_ data: Data) -> String? {
        guard let attributed = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else { return nil }
        let range = NSRange(location: 0, length: attributed.length)
        guard let htmlData = try? attributed.data(
            from: range,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.html]
        ) else { return nil }
        return String(data: htmlData, encoding: .utf8)
    }

    private static func enableManualAccessibilityIfNeeded(_ appElement: AXUIElement, pid: pid_t, bundleId: String) {
        guard isChromiumOrElectronApp(bundleId: bundleId) else { return }
        manualAxLock.lock()
        let alreadyAttempted = manualAxEnabledPIDs.contains(pid)
        if !alreadyAttempted {
            manualAxEnabledPIDs.insert(pid)
        }
        manualAxLock.unlock()
        if !alreadyAttempted {
            AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    private static func readBrowserTabInfo(bundleId: String) -> (url: String, title: String)? {
        let lower = bundleId.lowercased()
        let scriptSource: String?
        if lower == "com.apple.safari" || lower == "com.apple.safaritechnologypreview" {
            scriptSource = """
            tell application id "\(bundleId)"
                if (count of windows) > 0 then
                    return (URL of current tab of front window) & linefeed & (name of current tab of front window)
                end if
            end tell
            """
        } else if [
            "com.google.chrome", "com.google.chrome.canary", "com.brave.browser",
            "com.microsoft.edgemac", "company.thebrowser.browser", "com.vivaldi.vivaldi",
            "org.chromium.chromium",
        ].contains(lower) {
            scriptSource = """
            tell application id "\(bundleId)"
                if (count of windows) > 0 then
                    return (URL of active tab of front window) & linefeed & (title of active tab of front window)
                end if
            end tell
            """
        } else {
            scriptSource = nil
        }

        guard let source = scriptSource,
              let combined = runOsascriptWithTimeout(source, timeout: appleScriptTimeoutSeconds),
              !combined.isEmpty else { return nil }
        let parts = combined.components(separatedBy: "\n")
        let url = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return url.isEmpty ? nil : (url, title)
    }

    private static func runOsascriptWithTimeout(_ source: String, timeout: TimeInterval) -> String? {
        let process = Process()
        let stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func copySelectedText(from focused: AXUIElement) -> String? {
        if let direct = copyStringAttribute(focused, attr: kAXSelectedTextAttribute),
           !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return direct
        }
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else {
            return nil
        }
        let axRange = unsafeDowncast(rangeValue as AnyObject, to: AXValue.self)
        var cfRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axRange, .cfRange, &cfRange), cfRange.length > 0 else {
            return nil
        }
        var paramValue: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
            focused,
            kAXStringForRangeParameterizedAttribute as CFString,
            axRange,
            &paramValue
        ) == .success, let str = paramValue as? String, !str.isEmpty {
            return str
        }
        return nil
    }

    private static func copyElementAttribute(_ element: AXUIElement, attr: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value as AnyObject, to: AXUIElement.self)
    }

    private static func copyStringAttribute(_ element: AXUIElement, attr: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success else { return nil }
        if let str = value as? String { return str }
        if let url = value as? URL { return url.absoluteString }
        return nil
    }

    private static func copySelectedRangeLocation(_ element: AXUIElement) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value as AnyObject, to: AXValue.self)
        var cfRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axValue, .cfRange, &cfRange) else { return nil }
        return cfRange.location
    }
}
#endif
