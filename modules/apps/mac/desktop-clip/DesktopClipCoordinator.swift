#if os(macOS)
import AppKit
import FocalCore
import Foundation

/// Orchestrates the independent macOS Desktop Clip subsystem:
/// global `⌥⇧S` hotkey, external-app selection/copy bubble, timeout-guarded capture pipeline,
/// floating editor panel, and live settings updates.
@MainActor
final class DesktopClipCoordinator: ObservableObject {
    static let triggerCaptureNotification = Notification.Name("focal.desktopClip.triggerCapture")
    static let didWritePasteboardNotification = Notification.Name("focal.desktopClip.didWritePasteboard")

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
        },
        onClipSaved: { [weak self] result in
            self?.handleClipSaved(result)
        }
    )

    private unowned let coordinator: AppCoordinator
    private var notificationObservers: [NSObjectProtocol] = []
    private var captureWatchdogTask: Task<Void, Never>?
    private var captureGeneration: UInt64 = 0
    private var isStarted: Bool = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        popoverController.onClipTapped = { [weak self] trigger in
            self?.triggerCapture(trigger: trigger)
        }
        selectionMonitor.shouldSuppressPopover = { [weak self] in
            guard let self else { return false }
            return self.isCapturing || (self.panelController.isVisible && NSApp.isActive)
        }
        selectionMonitor.onSelectionDetected = { [weak self] mouseLocation, trigger in
            self?.popoverController.show(near: mouseLocation, triggerKind: trigger)
        }
        selectionMonitor.onSelectionCleared = { [weak self] in
            self?.popoverController.hide()
        }
    }

    /// Starts the desktop clip subsystem with default-on `⌥⇧S` hotkey and selection/copy bubble,
    /// then synchronizes persisted preferences from `ClipVaultService`.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        refreshAccessibilityPermission()
        applyRuntimeSettings(settings)
        selectionMonitor.start()

        let triggerObserver = NotificationCenter.default.addObserver(
            forName: Self.triggerCaptureNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.triggerCapture(trigger: .hotkey)
            }
        }
        let pasteboardObserver = NotificationCenter.default.addObserver(
            forName: Self.didWritePasteboardNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.selectionMonitor.acknowledgePasteboardChange()
            }
        }
        notificationObservers = [triggerObserver, pasteboardObserver]

        Task { [weak self] in
            await self?.reloadSettings()
        }
    }

    func stop() {
        isStarted = false
        captureWatchdogTask?.cancel()
        captureWatchdogTask = nil
        isCapturing = false
        hotkeyController.unregister()
        selectionMonitor.stop()
        popoverController.hide()
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()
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
        selectionMonitor.refreshEventMonitors()
    }

    func requestAccessibilityPermission() {
        let granted = DesktopClipAXReader.hasAccessibilityPermission(prompt: true)
        hasAccessibilityPermission = granted
        viewModel.updateAccessibilityPermission(granted)
        selectionMonitor.refreshEventMonitors()
    }

    func triggerCapture(trigger: DesktopClipTriggerKind = .hotkey) {
        guard !isCapturing else { return }
        isCapturing = true
        captureGeneration &+= 1
        let currentGen = captureGeneration
        popoverController.hide()
        selectionMonitor.setDismissMonitoringActive(false)

        captureWatchdogTask?.cancel()
        captureWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, !Task.isCancelled, self.captureGeneration == currentGen, self.isCapturing else {
                return
            }
            self.isCapturing = false
            self.selectionMonitor.acknowledgePasteboardChange()
        }

        Task { [weak self] in
            guard let self else { return }
            let captured = await self.captureService.captureCurrentContext(trigger: trigger)
            guard self.captureGeneration == currentGen else {
                self.selectionMonitor.acknowledgePasteboardChange()
                return
            }
            self.captureWatchdogTask?.cancel()
            self.captureWatchdogTask = nil
            self.isCapturing = false
            self.selectionMonitor.acknowledgePasteboardChange()
            self.hasAccessibilityPermission = captured.result.hasAccessibilityPermission
            self.viewModel.apply(capture: captured.result, settings: self.settings)
            self.panelController.show(viewModel: self.viewModel, previousApp: captured.previousApp)
        }
    }

    private func handleClipSaved(_ result: DesktopClipSaveResult) {
        guard let repoPath = coordinator.activeSpace?.repoPath else { return }
        let vaultURL = URL(fileURLWithPath: repoPath, isDirectory: true).standardizedFileURL
        let activeCoordinator = coordinator
        Task { @MainActor in
            await FocalMacVaultCaptureBridge.shared.ingestDesktopClip(
                result: result,
                vaultRootURL: vaultURL,
                coordinator: activeCoordinator
            )
        }
    }

    private func applyRuntimeSettings(_ current: ClipSettings) {
        hotkeyController.configure(enabled: current.macHotkeyEnabled) { [weak self] in
            self?.triggerCapture(trigger: .hotkey)
        }
        selectionMonitor.isEnabled = current.macSelectionPopoverEnabled
        if !current.macSelectionPopoverEnabled {
            popoverController.hide()
        }
    }
}
#endif
