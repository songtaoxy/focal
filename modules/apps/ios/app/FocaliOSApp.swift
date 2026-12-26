#if os(iOS)
import AppIntents
import FocalDesign
import SwiftUI

/// iOS application entrypoint injecting `AppCoordinator`, deep links, pasteboard wake probe,
/// and the floating Clipboard-to-iCloud-Markdown capsule controller.
@main
struct FocaliOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var coordinator = AppCoordinator()
    @StateObject private var mtableSession = iOSFocalMTableSession()
    @StateObject private var wakeDetector = PasteboardWakeDetector()
    @StateObject private var clipController = iOSClipCapsuleController()

    private var activeVaultRootPath: String? {
        coordinator.activeVault?.primaryRootPath ?? coordinator.activeSpace?.repoPath
    }

    var body: some Scene {
        WindowGroup {
            iOSFocusListView(
                coordinator: coordinator,
                mtableSession: mtableSession,
                wakeDetector: wakeDetector,
                clipController: clipController
            )
            .onOpenURL { url in
                Task {
                    await coordinator.handleDeepLink(url)
                }
            }
            .onAppear {
                FocalHaptics.prepare()
                FocalAppShortcuts.updateAppShortcutParameters()
                if let signal = wakeDetector.probe() {
                    clipController.handleWakeSignal(signal)
                }
                Task {
                    await coordinator.bootstrapVaults()
                    await mtableSession.attach(vaultRootPath: activeVaultRootPath)
                }
            }
            .onChange(of: activeVaultRootPath) { _, newPath in
                Task { await mtableSession.attach(vaultRootPath: newPath) }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    FocalHaptics.prepare()
                    if let signal = wakeDetector.probe() {
                        clipController.handleWakeSignal(signal)
                    }
                    Task {
                        await coordinator.refreshWorkspaceOnForeground()
                        await mtableSession.attach(vaultRootPath: activeVaultRootPath)
                    }
                }
            }
        }
    }
}
#endif
