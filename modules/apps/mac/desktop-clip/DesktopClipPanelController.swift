#if os(macOS)
import AppKit
import SwiftUI

private final class DesktopClipFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Manages the independent floating `NSPanel` for desktop clipping (`⌥⇧S` / selection bubble),
/// decoupled from Focal's task QuickHUD (`⌘⇧Space`).
@MainActor
final class DesktopClipPanelController: NSObject, NSWindowDelegate {
    private static let defaultContentSize = NSSize(width: 580, height: 520)
    private static let minContentSize = NSSize(width: 500, height: 420)

    private var panel: DesktopClipFloatingPanel?
    private var hostingController: NSHostingController<DesktopClipPanelView>?
    private weak var previousApp: NSRunningApplication?
    private var escapeMonitor: Any?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(viewModel: DesktopClipViewModel, previousApp: NSRunningApplication?) {
        self.previousApp = previousApp
        let rootView = DesktopClipPanelView(
            viewModel: viewModel,
            onClose: { [weak self] restorePrevious in
                self?.hide(restorePreviousApp: restorePrevious)
            }
        )

        let targetPanel = ensurePanel(rootView: rootView)
        hostingController?.rootView = rootView
        if targetPanel.frame.width < Self.minContentSize.width || targetPanel.frame.height < Self.minContentSize.height {
            targetPanel.setContentSize(Self.defaultContentSize)
        }

        positionNearActiveScreen(targetPanel)
        if targetPanel.isMiniaturized {
            targetPanel.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
        installEscapeMonitor()
    }

    func hide(restorePreviousApp: Bool = true) {
        removeEscapeMonitor()
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        }
        if restorePreviousApp, let app = previousApp, !app.isTerminated {
            app.activate(options: [])
        }
        previousApp = nil
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        removeEscapeMonitor()
        previousApp = nil
    }

    private func ensurePanel(rootView: DesktopClipPanelView) -> DesktopClipFloatingPanel {
        if let existing = panel {
            return existing
        }

        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        hostingController = host

        let created = DesktopClipFloatingPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.title = "桌面剪藏 · Focal"
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isMovableByWindowBackground = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.contentViewController = host
        created.contentMinSize = Self.minContentSize
        // Assigning contentViewController after contentRect shrinks an NSHostingController
        // with empty sizingOptions down to 1x1 unless size is re-applied afterwards.
        created.setContentSize(Self.defaultContentSize)
        created.delegate = self

        panel = created
        return created
    }

    private func positionNearActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.midY - size.height / 2 + 24
        let clampedX = max(visible.minX + 16, min(x, visible.maxX - size.width - 16))
        let clampedY = max(visible.minY + 16, min(y, visible.maxY - size.height - 16))
        panel.setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, event.keyCode == 53 else { return event }
            Task { @MainActor [weak self] in
                self?.hide(restorePreviousApp: true)
            }
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }
}
#endif
