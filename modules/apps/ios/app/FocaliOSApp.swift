#if os(iOS)
import FocalDesign
import SwiftUI

/// iOS application entrypoint injecting `AppCoordinator`, deep links, and pasteboard wake probe.
@main
struct FocaliOSApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var coordinator = AppCoordinator()
    @StateObject private var wakeDetector = PasteboardWakeDetector()

    var body: some Scene {
        WindowGroup {
            iOSFocusListView(coordinator: coordinator, wakeDetector: wakeDetector)
                .onOpenURL { url in
                    Task {
                        await coordinator.handleDeepLink(url)
                    }
                }
                .onAppear {
                    FocalHaptics.prepare()
                    _ = wakeDetector.probe()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        FocalHaptics.prepare()
                        _ = wakeDetector.probe()
                    }
                }
        }
    }
}
#endif
