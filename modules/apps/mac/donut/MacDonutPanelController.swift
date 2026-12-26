#if os(macOS)
import AppKit
import DonutKit
import FocalCore
import SwiftUI

private final class DonutFloatingPanel: NSPanel {
    var onTitlebarDoubleClick: (() -> Void)?
    private var suppressNextDoubleClickUp = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if suppressNextDoubleClickUp && event.type == .leftMouseUp {
            suppressNextDoubleClickUp = false
            return
        }
        if event.type == .leftMouseDown,
           event.clickCount == 2,
           shouldInterceptTitlebarDoubleClick(at: event.locationInWindow) {
            suppressNextDoubleClickUp = true
            onTitlebarDoubleClick?()
            return
        }
        super.sendEvent(event)
    }

    private func shouldInterceptTitlebarDoubleClick(at pointInWindow: NSPoint) -> Bool {
        let bandHeight = max(frame.height - contentLayoutRect.maxY, 38)
        guard pointInWindow.y >= frame.height - bandHeight else { return false }
        let rootView = contentView?.superview ?? contentView
        guard let hitView = rootView?.hitTest(pointInWindow) else { return true }
        return !isInteractiveHitView(hitView)
    }

    private func isInteractiveHitView(_ view: NSView) -> Bool {
        let windowButtons: [NSView] = [
            standardWindowButton(.closeButton),
            standardWindowButton(.miniaturizeButton),
            standardWindowButton(.zoomButton),
        ].compactMap { $0 }

        var cursor: NSView? = view
        while let current = cursor {
            if windowButtons.contains(where: { $0 === current }) {
                return true
            }
            let typeName = String(describing: type(of: current))
            if typeName.contains("NSToolbar") {
                return true
            }
            if current is NSText || current is NSTextView {
                return true
            }
            if let textField = current as? NSTextField {
                // Static non-editable, non-selectable title labels should still allow blank titlebar double-click.
                if textField.isEditable || textField.isSelectable {
                    return true
                }
            } else if current is NSControl {
                return true
            }
            cursor = current.superview
        }
        return false
    }
}

/// Manages the independent movable/resizable floating `NSPanel` for Donut AI assistant on macOS.
@MainActor
final class MacDonutPanelController: NSObject, ObservableObject, NSWindowDelegate {
    private let sizeStore: MacDonutPanelSizeStore
    private var panel: DonutFloatingPanel?
    private var hostingController: NSHostingController<AnyView>?
    private var toggleState = DonutPanelSizeToggleState()
    private var isProgrammaticResize = false
    private(set) var isVisible = false
    var currentPanelWindow: NSWindow? { panel }
    var onVisibilityChange: ((Bool) -> Void)?

    init(sizeStore: MacDonutPanelSizeStore = .shared) {
        self.sizeStore = sizeStore
        super.init()
        sizeStore.onApplySize = { [weak self] size, animate in
            self?.applyContentSize(size, animate: animate)
        }
    }

    func show<Content: View>(rootView: Content) {
        let targetPanel = ensurePanel(rootView: AnyView(rootView))
        hostingController?.rootView = AnyView(rootView)

        let screen = activeScreen(for: targetPanel)
        let visible = screen.map { Self.rect(from: $0.visibleFrame) }
            ?? DonutPanelRect(x: 0, y: 0, width: 1440, height: 900)
        let initialSize = currentContentSize(of: targetPanel)
        let rawOrigin = sizeStore.savedOrigin
            ?? DonutPanelSizeBounds.defaultOrigin(size: initialSize, visibleFrame: visible)
        let clampedOrigin = DonutPanelSizeBounds.clampedOrigin(
            for: rawOrigin,
            size: DonutPanelSize(width: Double(targetPanel.frame.width), height: Double(targetPanel.frame.height)),
            visibleFrame: visible
        )

        isProgrammaticResize = true
        targetPanel.setFrameOrigin(NSPoint(x: clampedOrigin.x, y: clampedOrigin.y))
        isProgrammaticResize = false

        if targetPanel.isMiniaturized {
            targetPanel.deminiaturize(nil)
        }
        targetPanel.makeKeyAndOrderFront(nil)
        isVisible = true
        sizeStore.syncMetrics(contentSize: initialSize, screenSize: visible.size)
        onVisibilityChange?(true)
    }

    func hide() {
        guard let panel, panel.isVisible else {
            isVisible = false
            return
        }
        panel.orderOut(nil)
        isVisible = false
        onVisibilityChange?(false)
    }

    func syncAppearance(_ mode: DonutAppearanceMode) {
        panel?.appearance = NSAppearance(named: mode == .dark ? .darkAqua : .aqua)
    }

    func applyContentSize(_ size: DonutPanelSize, animate: Bool) {
        let clamped = DonutPanelSizeBounds.clampSize(size)
        guard let panel else {
            sizeStore.syncMetrics(contentSize: clamped, screenSize: nil)
            return
        }
        let targetFrameRect = panel.frameRect(
            forContentRect: NSRect(x: 0, y: 0, width: clamped.width, height: clamped.height)
        )
        let newSize = DonutPanelSize(width: Double(targetFrameRect.width), height: Double(targetFrameRect.height))
        let screen = activeScreen(for: panel)
        let visible = screen.map { Self.rect(from: $0.visibleFrame) }
            ?? DonutPanelRect(x: 0, y: 0, width: 1440, height: 900)
        let newOrigin = DonutPanelSizeBounds.recenteredOrigin(
            from: Self.rect(from: panel.frame),
            newSize: newSize,
            visibleFrame: visible
        )
        let finalFrame = NSRect(x: newOrigin.x, y: newOrigin.y, width: newSize.width, height: newSize.height)

        isProgrammaticResize = true
        panel.setFrame(finalFrame, display: true, animate: animate)
        isProgrammaticResize = false
        sizeStore.syncMetrics(contentSize: clamped, screenSize: visible.size)
        if panel.isVisible {
            sizeStore.updateOrigin(newOrigin)
        }
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        _ = window
        _ = newFrame
        return false
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, panel === (notification.object as? NSWindow),
              panel.isVisible, !isProgrammaticResize else { return }
        sizeStore.updateOrigin(DonutPanelPoint(x: Double(panel.frame.origin.x), y: Double(panel.frame.origin.y)))
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel, panel === (notification.object as? NSWindow) else { return }
        let contentSize = currentContentSize(of: panel)
        let screenSize = activeScreen(for: panel).map { Self.rect(from: $0.visibleFrame).size }
        sizeStore.syncMetrics(contentSize: contentSize, screenSize: screenSize)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel, panel === (notification.object as? NSWindow), !isProgrammaticResize else { return }
        toggleState.recordManualResize(to: currentContentSize(of: panel), defaultSize: sizeStore.defaultSize)
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        isVisible = false
        onVisibilityChange?(false)
    }

    private func handleTitlebarDoubleClick() {
        guard let panel else { return }
        let current = currentContentSize(of: panel)
        guard let target = toggleState.toggleTarget(currentSize: current, defaultSize: sizeStore.defaultSize) else {
            return
        }
        applyContentSize(target, animate: true)
    }

    private func ensurePanel(rootView: AnyView) -> DonutFloatingPanel {
        if let existing = panel {
            return existing
        }

        let initial = DonutPanelSizeBounds.clampSize(sizeStore.currentSize)
        let initialNSSize = NSSize(width: initial.width, height: initial.height)
        let host = NSHostingController(rootView: rootView)
        host.sizingOptions = []
        hostingController = host

        let created = DonutFloatingPanel(
            contentRect: NSRect(origin: .zero, size: initialNSSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "甜圈 AI 助手"
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.titlebarSeparatorStyle = .none
        created.isMovableByWindowBackground = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.hidesOnDeactivate = true
        created.isReleasedWhenClosed = false
        created.contentViewController = host
        hideStandardWindowButtons(on: created)
        created.contentMinSize = NSSize(width: DonutPanelSizeBounds.minWidth, height: DonutPanelSizeBounds.minHeight)
        created.contentMaxSize = NSSize(width: DonutPanelSizeBounds.maxWidth, height: DonutPanelSizeBounds.maxHeight)
        created.setContentSize(initialNSSize)
        created.delegate = self
        created.onTitlebarDoubleClick = { [weak self] in
            self?.handleTitlebarDoubleClick()
        }

        panel = created
        return created
    }

    private func hideStandardWindowButtons(on target: NSPanel) {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = target.standardWindowButton(kind) {
                button.isHidden = true
                button.isEnabled = false
            }
        }
    }

    private func currentContentSize(of panel: NSPanel) -> DonutPanelSize {
        let contentRect = panel.contentRect(forFrameRect: panel.frame)
        return DonutPanelSizeBounds.clampSize(
            DonutPanelSize(width: Double(contentRect.width), height: Double(contentRect.height))
        )
    }

    private func activeScreen(for panel: NSPanel) -> NSScreen? {
        if let saved = sizeStore.savedOrigin {
            let pt = NSPoint(x: saved.x + 24, y: saved.y + 24)
            if let matched = NSScreen.screens.first(where: { $0.frame.contains(pt) }) {
                return matched
            }
        }
        return panel.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func rect(from nsRect: NSRect) -> DonutPanelRect {
        DonutPanelRect(
            x: Double(nsRect.origin.x),
            y: Double(nsRect.origin.y),
            width: Double(nsRect.size.width),
            height: Double(nsRect.size.height)
        )
    }
}
#endif
