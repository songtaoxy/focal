import Foundation
import FocalCore
import MTableKernel

/// Focal v4.0 cross-platform bridge module entry point (zero UI framework dependencies).
public enum FocalVaultBridgeModule {
    public static let bridgeVersion = "4.0.0"

    public static var isAvailable: Bool {
        true
    }
}
