#if os(iOS)
import SwiftUI

@main
struct FocaliOSApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Focal iOS (\(FocalSharedBootstrap.charterVersion))")
                .padding()
        }
    }
}
#endif
