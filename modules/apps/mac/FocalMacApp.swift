#if os(macOS)
import SwiftUI

@main
struct FocalMacApp: App {
    var body: some Scene {
        WindowGroup("Focal") {
            Text("Focal macOS (\(FocalSharedBootstrap.charterVersion))")
                .padding()
        }
    }
}
#endif
