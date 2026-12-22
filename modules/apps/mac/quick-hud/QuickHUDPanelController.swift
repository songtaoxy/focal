#if os(macOS)
import AppKit
import Combine
import FocalCore
import SwiftUI

/// Non-activating floating panel that accepts key input without stealing app activation.
private final class QuickHUDPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        _ = sender
        onEscape?()
    }
}

/// Observable holder bridging SwiftUI input state directly into the prewarmed `NSHostingView`.
@MainActor
private final class QuickHUDDraftModel: ObservableObject {
    @Published var text: String = ""
}

/// Prewarmed floating HUD controller designed for <10ms zero-focus-steal invocation above fullscreen IDEs.
@MainActor
public final class QuickHUDPanelController: ObservableObject {
    @Published public private(set) var isVisible: Bool = false
    @Published public private(set) var lastShowDurationMs: Double = 0

    private weak var coordinator: AppCoordinator?
    private let hotKeyPort: any QuickHUDHotKeyPort
    private let hotKeyChord: QuickHUDHotKeyChord
    private let draftModel = QuickHUDDraftModel()
    private var panel: QuickHUDPanel?
    private var isPrewarmed = false

    public init(
        coordinator: AppCoordinator? = nil,
        hotKeyPort: any QuickHUDHotKeyPort = NoOpQuickHUDHotKeyPort(),
        hotKeyChord: QuickHUDHotKeyChord = .shiftCommandSpace
    ) {
        self.coordinator = coordinator
        self.hotKeyPort = hotKeyPort
        self.hotKeyChord = hotKeyChord
    }

    deinit {
        // Hotkey unregistration is expected via `teardown()` on @MainActor prior to exit.
    }

    /// Binds the coordinator and prewarms the hidden `NSPanel` once without recreating windows.
    public func prewarm(coordinator: AppCoordinator? = nil) {
        if let coordinator {
            self.coordinator = coordinator
        }
        guard !isPrewarmed, let activeCoordinator = self.coordinator else { return }

        let initialRect = NSRect(x: 0, y: 0, width: 560, height: 88)
        let hudPanel = QuickHUDPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        hudPanel.level = .floating
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hudPanel.isFloatingPanel = true
        hudPanel.hidesOnDeactivate = false
        hudPanel.isReleasedWhenClosed = false
        hudPanel.isOpaque = false
        hudPanel.backgroundColor = .clear
        hudPanel.hasShadow = true
        hudPanel.ignoresMouseEvents = false
        hudPanel.alphaValue = 0
        hudPanel.onEscape = { [weak self] in
            self?.hide()
        }

        let hostView = NSHostingView(rootView: makeRootView(coordinator: activeCoordinator))
        hostView.frame = initialRect
        hudPanel.contentView = hostView
        hudPanel.setContentSize(hostView.fittingSize)
        hudPanel.contentView?.layoutSubtreeIfNeeded()
        hudPanel.orderOut(nil)

        self.panel = hudPanel
        self.isPrewarmed = true

        _ = hotKeyPort.register(chord: hotKeyChord) { [weak self] in
            self?.toggle()
        }
    }

    /// Shows the prewarmed panel by flipping `alphaValue` and `orderFrontRegardless()`.
    public func show(prefill: String? = nil) {
        let clock = ContinuousClock()
        let start = clock.now

        if !isPrewarmed {
            prewarm()
        }
        guard let hudPanel = panel else { return }

        if let prefill {
            draftModel.text = prefill
        } else if draftModel.text.isEmpty, let pending = coordinator?.pendingCaptureDraft {
            draftModel.text = pending
        }

        position(panel: hudPanel)
        hudPanel.alphaValue = 1
        hudPanel.orderFrontRegardless()
        hudPanel.makeKey()
        isVisible = true

        let elapsed = clock.now - start
        lastShowDurationMs = Double(elapsed.components.seconds) * 1_000.0
            + Double(elapsed.components.attoseconds) / 1e15
    }

    /// Hides the panel using `orderOut` so the backing window stays warm for subsequent invocations.
    public func hide() {
        guard let hudPanel = panel else {
            isVisible = false
            return
        }
        hudPanel.alphaValue = 0
        hudPanel.orderOut(nil)
        isVisible = false
    }

    public func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    /// Routes `focal://capture` deep links directly into the prewarmed HUD.
    @discardableResult
    public func handleCaptureDeepLink(_ url: URL) -> Bool {
        guard case let .capture(text, _)? = FocalIntentRoutes.parse(url) else {
            return false
        }
        show(prefill: text)
        return true
    }

    public func teardown() {
        hotKeyPort.unregister()
        hide()
        panel = nil
        isPrewarmed = false
    }

    private func makeRootView(coordinator: AppCoordinator) -> some View {
        QuickHUDContainerView(
            coordinator: coordinator,
            draftModel: draftModel,
            hotKeyHint: hotKeyChord.displayString,
            onSubmit: { [weak self] text in
                self?.submitCapture(text)
            },
            onDismiss: { [weak self] in
                self?.hide()
            },
            onUndo: { [weak self] in
                self?.triggerUndo()
            }
        )
    }

    private func submitCapture(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let activeCoordinator = coordinator else {
            draftModel.text = trimmed
            return
        }

        // Preserve draft safely when no workspace is open or privacy fence blocks shared spooling.
        guard let session = activeCoordinator.activeSession else {
            draftModel.text = trimmed
            activeCoordinator.pendingCaptureDraft = trimmed
            activeCoordinator.errorBannerMessage = "当前无活跃仓库，捕获草稿已安全保留。"
            return
        }

        if SpoolCodec.containsPrivacyMarker(in: trimmed) {
            draftModel.text = trimmed
            activeCoordinator.pendingCaptureDraft = trimmed
            activeCoordinator.errorBannerMessage = "检测到 #private/@local，已阻断共享 _inbox_spool 并保留为本地草稿。"
            return
        }

        Task { @MainActor [weak self, weak activeCoordinator] in
            guard let activeCoordinator else { return }
            let anchorID = session.codec.generateAnchorID()
            let nowMs = UInt64(max(0, Date().timeIntervalSince1970 * 1000.0))
            let hlc = HLCTimestamp(physicalMs: nowMs, logical: 0, nodeID: "mac-quick-hud")
            let iso = ISO8601DateFormatter().string(from: Date())
            let payloadObject: [String: String] = [
                "type": "quick_capture",
                "anchorID": anchorID.rawValue,
                "text": trimmed,
                "source": "quick-hud",
                "createdAtISO8601": iso
            ]
            do {
                let payloadData = try JSONEncoder().encode(payloadObject)
                let envelope = SyncEnvelope(
                    anchorID: anchorID,
                    hlcTimestamp: hlc.canonicalString,
                    payload: payloadData
                )
                try await session.syncTransport.publish(envelope)
                _ = try await session.reconcilePathCSyncBusIfNeeded()
                await activeCoordinator.refreshActiveView()
                activeCoordinator.pendingCaptureDraft = nil
                activeCoordinator.errorBannerMessage = nil
                self?.draftModel.text = ""
                self?.hide()
            } catch {
                self?.draftModel.text = trimmed
                activeCoordinator.pendingCaptureDraft = trimmed
                activeCoordinator.errorBannerMessage = "写入 _inbox_spool 失败，草稿已保留：\(error.localizedDescription)"
            }
        }
    }

    private func triggerUndo() {
        guard let activeCoordinator = coordinator else { return }
        Task { @MainActor in
            await activeCoordinator.undo()
        }
    }

    private func position(panel hudPanel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let size = hudPanel.frame.size
        let x = visibleFrame.midX - (size.width / 2)
        let y = visibleFrame.maxY - (visibleFrame.height * 0.24) - size.height
        hudPanel.setFrameOrigin(NSPoint(x: x.rounded(), y: max(visibleFrame.minY + 40, y.rounded())))
    }
}

private struct QuickHUDContainerView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var draftModel: QuickHUDDraftModel
    let hotKeyHint: String
    let onSubmit: (String) -> Void
    let onDismiss: () -> Void
    let onUndo: () -> Void

    var body: some View {
        QuickHUDView(
            coordinator: coordinator,
            draftText: $draftModel.text,
            hotKeyHint: hotKeyHint,
            onSubmit: onSubmit,
            onDismiss: onDismiss,
            onUndo: onUndo
        )
    }
}
#endif
