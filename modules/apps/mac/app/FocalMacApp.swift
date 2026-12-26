#if os(macOS)
import AppKit
import SwiftUI
#if canImport(UserNotifications)
import UserNotifications
#endif

#if canImport(UserNotifications)
/// Forwards interactive macOS notification callbacks to `AppCoordinator` on `@MainActor`.
private final class FocalMacNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    weak var coordinator: AppCoordinator?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        _ = center
        _ = notification
        return [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        _ = center
        guard let parsed = UNUserNotificationScheduler.parseResponse(
            identifier: response.notification.request.identifier,
            actionIdentifier: response.actionIdentifier,
            userInfo: response.notification.request.content.userInfo
        ), let coordinator else {
            return
        }
        await coordinator.handleNotificationResponse(parsed)
    }
}
#endif

private final class FocalMacAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var launchHandler: (() -> Void)?
    @MainActor private var didRunLaunchHandler = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        Task { @MainActor in
            guard !self.didRunLaunchHandler else { return }
            self.didRunLaunchHandler = true
            Self.launchHandler?()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return false
    }
}

/// macOS application entrypoint injecting `AppCoordinator`, `DesktopClipCoordinator`,
/// `FocalLaunchAtLoginService`, `MenuBarExtra`, `Settings`, and `focal://` deep links.
@main
struct FocalMacApp: App {
    @NSApplicationDelegateAdaptor(FocalMacAppDelegate.self) private var appDelegate
    @StateObject private var coordinator: AppCoordinator
    @StateObject private var desktopClip: DesktopClipCoordinator
    @StateObject private var launchAtLogin: FocalLaunchAtLoginService
    @StateObject private var quickHUD: QuickHUDPanelController
    @StateObject private var focusTimer = FocusTimerController()
    @StateObject private var triageStore = InboxTriageDiffStore()
    @StateObject private var donutStore = FocalDonutStore.shared
    @State private var showInboxTriage = false
    @State private var didBootstrapWave4 = false

    private let spaceRegistry = SpaceRegistry()
    #if canImport(UserNotifications)
    private let notificationScheduler = UNUserNotificationScheduler()
    private let notificationDelegate = FocalMacNotificationDelegate()
    #endif

    init() {
        let sharedCoordinator = AppCoordinator()
        let sharedLaunchAtLogin = FocalLaunchAtLoginService()
        let sharedDesktopClip = DesktopClipCoordinator(coordinator: sharedCoordinator)
        _coordinator = StateObject(wrappedValue: sharedCoordinator)
        _launchAtLogin = StateObject(wrappedValue: sharedLaunchAtLogin)
        _desktopClip = StateObject(wrappedValue: sharedDesktopClip)
        _quickHUD = StateObject(wrappedValue: QuickHUDPanelController(coordinator: sharedCoordinator))
        FocalMacAppDelegate.launchHandler = {
            sharedLaunchAtLogin.bootstrapDefaultIfNeeded()
            sharedDesktopClip.start()
        }
    }

    var body: some Scene {
        WindowGroup("Focal") {
            MacWorkspaceView(coordinator: coordinator)
                .frame(minWidth: 780, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
                .onAppear {
                    quickHUD.prewarm(coordinator: coordinator)
                }
                .task {
                    await bootstrapWave4IfNeeded()
                }
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
                .sheet(isPresented: $showInboxTriage) {
                    InboxTriageSplitView(coordinator: coordinator, store: triageStore)
                }
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(after: .newItem) {
                Button("快速捕获 (QuickHUD)") {
                    quickHUD.toggle()
                }
                .keyboardShortcut(.space, modifiers: [.command, .shift])

                Button("桌面剪藏") {
                    desktopClip.triggerCapture()
                }
                .keyboardShortcut("s", modifiers: [.option, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("撤销") {
                    Task { await coordinator.undo() }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!coordinator.canUndo)

                Button("重做") {
                    Task { await coordinator.redo() }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!coordinator.canRedo)
            }
        }

        MenuBarExtra {
            FocalMenuBarView(
                coordinator: coordinator,
                timer: focusTimer,
                onOpenQuickHUD: {
                    quickHUD.prewarm(coordinator: coordinator)
                    quickHUD.show()
                },
                onOpenInboxTriage: {
                    activateAndOpenInboxTriage()
                },
                onOpenTodayView: {
                    NSApp.activate(ignoringOtherApps: true)
                    if let url = FocalIntentRoutes.url(for: .view(id: "today")) {
                        Task { await coordinator.handleDeepLink(url) }
                    }
                },
                onOpenDesktopClip: {
                    desktopClip.triggerCapture()
                }
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: focusTimer.isRunning ? "timer" : "scope")
                if let readout = focusTimer.menuBarReadout {
                    Text(readout)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            FocalMacSettingsView(
                coordinator: coordinator,
                desktopClip: desktopClip,
                launchAtLogin: launchAtLogin,
                donutStore: donutStore
            )
        }
    }

    private func bootstrapWave4IfNeeded() async {
        guard !didBootstrapWave4 else { return }
        didBootstrapWave4 = true
        await coordinator.bindSpaceRegistry(spaceRegistry)
        await coordinator.bootstrapVaults()
        #if canImport(UserNotifications)
        coordinator.bindNotificationScheduler(notificationScheduler)
        if Self.hasValidAppBundle() {
            notificationDelegate.coordinator = coordinator
            UNUserNotificationCenter.current().delegate = notificationDelegate
            await notificationScheduler.registerCategories()
            _ = await notificationScheduler.requestAuthorization()
        }
        #endif
    }

    private func handleIncomingURL(_ url: URL) {
        if case let .view(id)? = FocalIntentRoutes.parse(url),
           id.lowercased() == "inbox_triage" {
            activateAndOpenInboxTriage()
            return
        }
        _ = quickHUD.handleCaptureDeepLink(url)
        Task {
            await coordinator.handleDeepLink(url)
        }
    }

    private func activateAndOpenInboxTriage() {
        NSApp.activate(ignoringOtherApps: true)
        triageStore.loadInboxItems(from: coordinator)
        showInboxTriage = true
    }

    private static func hasValidAppBundle() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return false
        }
        return Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }
}
#endif
