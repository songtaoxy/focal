#if os(macOS)
import SwiftUI

/// Lightweight toolbar button and sheet mount keeping `MacWorkspaceView` under the 250-line charter cap.
private struct MacTriageSheetModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var store = InboxTriageDiffStore()
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        store.loadInboxItems(from: coordinator)
                        isPresented = true
                    } label: {
                        Label("AI 分拣", systemImage: "sparkles.rectangle.stack")
                    }
                    .disabled(coordinator.activeSpace == nil)
                    .help("打开 AI 收件箱分拣 Split Diff 审阅视图")
                }
            }
            .sheet(isPresented: $isPresented) {
                InboxTriageSplitView(coordinator: coordinator, store: store)
            }
    }
}

extension View {
    func macInboxTriageSupport(coordinator: AppCoordinator) -> some View {
        modifier(MacTriageSheetModifier(coordinator: coordinator))
    }
}
#endif
