#if os(macOS)
import AppKit
import Foundation

/// Global mouse-up selection detector that surfaces a lightweight clip popover
/// whenever text is highlighted in another macOS application.
@MainActor
final class DesktopClipSelectionMonitor {
    var isEnabled: Bool {
        didSet {
            if !isEnabled {
                cancelAndClear()
            }
        }
    }

    var shouldSuppressPopover: (() -> Bool)?
    var onSelectionDetected: ((NSPoint) -> Void)?
    var onSelectionCleared: (() -> Void)?

    private var mouseUpMonitor: Any?
    private var dismissMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private let debounceNanoseconds: UInt64 = 90_000_000

    init(isEnabled: Bool = true) {
        self.isEnabled = isEnabled
    }

    func start() {
        guard mouseUpMonitor == nil else { return }

        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleCheck()
            }
        }

        dismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.cancelAndClear()
            }
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.cancelAndClear()
            }
        }
    }

    func stop() {
        cancelAndClear()
        if let mouseUpMonitor {
            NSEvent.removeMonitor(mouseUpMonitor)
            self.mouseUpMonitor = nil
        }
        if let dismissMonitor {
            NSEvent.removeMonitor(dismissMonitor)
            self.dismissMonitor = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }

    private func cancelAndClear() {
        generation &+= 1
        debounceTask?.cancel()
        debounceTask = nil
        onSelectionCleared?()
    }

    private func scheduleCheck() {
        guard isEnabled else { return }
        if shouldSuppressPopover?() == true {
            cancelAndClear()
            return
        }

        generation &+= 1
        let currentGen = generation
        debounceTask?.cancel()

        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: self?.debounceNanoseconds ?? 90_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.generation == currentGen,
                  self.isEnabled,
                  self.shouldSuppressPopover?() != true else { return }
            guard DesktopClipAXReader.hasAccessibilityPermission(prompt: false) else { return }
            guard let frontApp = NSWorkspace.shared.frontmostApplication,
                  frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else { return }

            let pid = frontApp.processIdentifier
            let bundleId = frontApp.bundleIdentifier ?? ""
            let mouseLocation = NSEvent.mouseLocation

            let hasSelection = await Task.detached(priority: .userInitiated) {
                let text = DesktopClipAXReader.readPassiveSelectedText(pid: pid, bundleId: bundleId)
                return !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }.value

            guard self.generation == currentGen,
                  self.isEnabled,
                  self.shouldSuppressPopover?() != true else { return }
            if hasSelection {
                self.onSelectionDetected?(mouseLocation)
            } else {
                self.onSelectionCleared?()
            }
        }
    }
}
#endif
