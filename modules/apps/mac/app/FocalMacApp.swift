#if os(macOS)
import SwiftUI

/// macOS application entrypoint injecting `AppCoordinator`, undo/redo shortcuts, and deep links.
@main
struct FocalMacApp: App {
    @StateObject private var coordinator: AppCoordinator
    @StateObject private var quickHUD: QuickHUDPanelController

    init() {
        let sharedCoordinator = AppCoordinator()
        _coordinator = StateObject(wrappedValue: sharedCoordinator)
        _quickHUD = StateObject(wrappedValue: QuickHUDPanelController(coordinator: sharedCoordinator))
    }

    var body: some Scene {
        WindowGroup("Focal") {
            MacWorkspaceView(coordinator: coordinator)
                .frame(minWidth: 780, minHeight: 520)
                .onAppear {
                    quickHUD.prewarm(coordinator: coordinator)
                }
                .onOpenURL { url in
                    _ = quickHUD.handleCaptureDeepLink(url)
                    Task {
                        await coordinator.handleDeepLink(url)
                    }
                }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("快速捕获 (QuickHUD)") {
                    quickHUD.toggle()
                }
                .keyboardShortcut(.space, modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("撤销") {
                    Task {
                        await coordinator.undo()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!coordinator.canUndo)

                Button("重做") {
                    Task {
                        await coordinator.redo()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!coordinator.canRedo)
            }
        }
    }
}
#endif
