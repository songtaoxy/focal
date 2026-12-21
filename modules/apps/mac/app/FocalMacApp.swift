#if os(macOS)
import SwiftUI

/// macOS application entrypoint injecting `AppCoordinator`, undo/redo shortcuts, and deep links.
@main
struct FocalMacApp: App {
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup("Focal") {
            MacWorkspaceView(coordinator: coordinator)
                .frame(minWidth: 780, minHeight: 520)
                .onOpenURL { url in
                    Task {
                        await coordinator.handleDeepLink(url)
                    }
                }
        }
        .commands {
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
