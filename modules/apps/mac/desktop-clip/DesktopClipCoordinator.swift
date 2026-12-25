#if os(macOS)
import AppKit
import FocalCore
import Foundation

/// Orchestrates the independent macOS Desktop Clip subsystem:
/// global `⌥⇧S` hotkey, external-app selection bubble, capture pipeline,
/// floating editor panel, and live settings updates.
@MainActor
final class DesktopClipCoordinator: ObservableObject {
    static let triggerCaptureNotification = Notification.Name("focal.desktopClip.triggerCapture")

    @Published private(set) var settings: ClipSettings = ClipSettings()
    @Published private(set) var hasAccessibilityPermission: Bool = false
    @Published private(set) var isCapturing: Bool = false

    private let hotkeyController = DesktopClipHotkeyController()
    private let selectionMonitor = DesktopClipSelectionMonitor(isEnabled: true)
    private let popoverController = DesktopClipPopoverController()
    private let captureService = DesktopClipCaptureService()
    private let panelController = DesktopClipPanelController()
    private lazy var viewModel = DesktopClipViewModel(
        coordinator: coordinator,
        onRequestAccessibility: { [weak self] in
            self?.requestAccessibilityPermission()
        }
    )

    private unowned let coordinator: AppCoordinator
    private var notificationObserver: NSObjectProtocol?
    private var isStarted: Bool = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        popoverController.onClipTapped = { [weak self] in
            self?.triggerCapture()
        }
        selectionMonitor.shouldSuppressPopover = { [weak self] in
            guard let self else { return false }
            return self.panelController.isVisible || self.isCapturing
        }
        selectionMonitor.onSelectionDetected = { [weak self] mouseLocation in
            self?.popoverController.show(near: mouseLocation)
        }
        selectionMonitor.onSelectionCleared = { [weak self] in
            self?.popoverController.hide()
        }
    }

    /// Starts the desktop clip subsystem with default-on `⌥⇧S` hotkey and selection bubble,
    /// then synchronizes persisted preferences from `ClipVaultService`.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        refreshAccessibilityPermission()
        applyRuntimeSettings(settings)
        selectionMonitor.start()

        notificationObserver = NotificationCenter.default.addObserver(
            forName: Self.triggerCaptureNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerCapture()
            }
        }

        Task { [weak self] in
            await self?.reloadSettings()
        }
    }

    func stop() {
        isStarted = false
        hotkeyController.unregister()
        selectionMonitor.stop()
        popoverController.hide()
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
            self.notificationObserver = nil
        }
    }

    func reloadSettings() async {
        let loaded = await ClipVaultService.shared.loadSettings()
        settings = loaded
        applyRuntimeSettings(loaded)
    }

    func updateSettings(_ updated: ClipSettings) {
        settings = updated
        applyRuntimeSettings(updated)
        Task {
            await ClipVaultService.shared.saveSettings(updated)
        }
    }

    func refreshAccessibilityPermission() {
        let granted = DesktopClipAXReader.hasAccessibilityPermission(prompt: false)
        hasAccessibilityPermission = granted
        viewModel.updateAccessibilityPermission(granted)
    }

    func requestAccessibilityPermission() {
        let granted = DesktopClipAXReader.hasAccessibilityPermission(prompt: true)
        hasAccessibilityPermission = granted
        viewModel.updateAccessibilityPermission(granted)
    }

    func triggerCapture() {
        guard !isCapturing else { return }
        isCapturing = true
        popoverController.hide()
        Task { [weak self] in
            guard let self else { return }
            defer { self.isCapturing = false }
            let captured = await self.captureService.captureCurrentContext()
            self.hasAccessibilityPermission = captured.result.hasAccessibilityPermission
            self.viewModel.apply(capture: captured.result, settings: self.settings)
            self.panelController.show(viewModel: self.viewModel, previousApp: captured.previousApp)
        }
    }

    private func applyRuntimeSettings(_ current: ClipSettings) {
        hotkeyController.configure(enabled: current.macHotkeyEnabled) { [weak self] in
            self?.triggerCapture()
        }
        selectionMonitor.isEnabled = current.macSelectionPopoverEnabled
        if !current.macSelectionPopoverEnabled {
            popoverController.hide()
        }
    }
}
#endif
