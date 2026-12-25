#if os(macOS)
import AppKit
import SwiftUI

private final class NonActivatingClipPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        _ = event
        return true
    }
}

private struct DesktopClipPopoverPillView: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Text("剪藏")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.primary.opacity(0.16), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .padding(4)
    }
}

/// Floating non-activating selection/copy bubble shown near text in external apps.
@MainActor
final class DesktopClipPopoverController {
    var onClipTapped: ((DesktopClipTriggerKind) -> Void)?

    private var panel: NonActivatingClipPopoverPanel?
    private var dismissTask: Task<Void, Never>?
    private var currentTriggerKind: DesktopClipTriggerKind = .selectionPopover

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(near mouseLocation: NSPoint, triggerKind: DesktopClipTriggerKind = .selectionPopover) {
        currentTriggerKind = triggerKind
        let panel = ensurePanel()
        panel.contentView?.layoutSubtreeIfNeeded()
        let contentSize = panel.contentView?.fittingSize ?? NSSize(width: 82, height: 36)
        panel.setContentSize(contentSize)
        panel.setFrameOrigin(clampedOrigin(near: mouseLocation, panelSize: contentSize))
        panel.orderFrontRegardless()
        scheduleAutoDismiss()
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func ensurePanel() -> NonActivatingClipPopoverPanel {
        if let existing = panel { return existing }
        let created = NonActivatingClipPopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 82, height: 36),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = false
        created.ignoresMouseEvents = false
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.contentView = FirstMouseHostingView(rootView: DesktopClipPopoverPillView { [weak self] in
            guard let self else { return }
            let trigger = self.currentTriggerKind
            self.hide()
            self.onClipTapped?(trigger)
        })
        panel = created
        return created
    }

    private func clampedOrigin(near mouseLocation: NSPoint, panelSize: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            return NSPoint(x: mouseLocation.x + 10, y: mouseLocation.y + 12)
        }
        let margin: CGFloat = 8
        var x = mouseLocation.x + 10
        var y = mouseLocation.y + 12
        if y + panelSize.height > visible.maxY - margin {
            y = mouseLocation.y - panelSize.height - 12
        }
        x = max(visible.minX + margin, min(x, visible.maxX - panelSize.width - margin))
        y = max(visible.minY + margin, min(y, visible.maxY - panelSize.height - margin))
        return NSPoint(x: x, y: y)
    }

    private func scheduleAutoDismiss() {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }
}
#endif
