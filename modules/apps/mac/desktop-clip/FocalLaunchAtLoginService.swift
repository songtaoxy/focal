#if os(macOS)
import AppKit
import Foundation
import ServiceManagement

/// Manages macOS Launch at Login for Focal with `SMAppService.mainApp`
/// plus a LaunchAgent fallback so zero-Xcode CLT `.app` bundles also launch reliably at boot.
@MainActor
final class FocalLaunchAtLoginService: ObservableObject {
    private static let bootstrappedKey = "focal.mac.launch_at_login.bootstrapped.v1"
    private static let userEnabledKey = "focal.mac.launch_at_login.enabled.v1"
    private static let launchAgentLabel = "com.focal.app.FocalMac.login"

    @Published private(set) var isEnabled: Bool = true
    @Published private(set) var statusDescription: String = "未检查"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshStatus()
    }

    /// Enables Launch at Login on first launch so Focal starts automatically with macOS.
    func bootstrapDefaultIfNeeded() {
        if !defaults.bool(forKey: Self.bootstrappedKey) {
            defaults.set(true, forKey: Self.bootstrappedKey)
            setEnabled(true)
        } else {
            let desired = defaults.bool(forKey: Self.userEnabledKey)
            let smStatus = SMAppService.mainApp.status
            let hasAgent = FileManager.default.fileExists(atPath: launchAgentURL.path)
            if desired && !hasAgent && smStatus != .enabled {
                setEnabled(true)
            } else {
                applyStatus(smStatus: smStatus, hasAgent: hasAgent)
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.userEnabledKey)
        if enabled {
            enableLoginItem()
        } else {
            disableLoginItem()
        }
        refreshStatus()
    }

    func refreshStatus() {
        applyStatus(
            smStatus: SMAppService.mainApp.status,
            hasAgent: FileManager.default.fileExists(atPath: launchAgentURL.path)
        )
    }

    private func applyStatus(smStatus: SMAppService.Status, hasAgent: Bool) {
        if smStatus == .enabled {
            isEnabled = true
            statusDescription = "已开启（系统登录项）"
        } else if hasAgent {
            isEnabled = true
            statusDescription = "已开启（LaunchAgent）"
        } else if smStatus == .requiresApproval {
            isEnabled = defaults.bool(forKey: Self.userEnabledKey)
            statusDescription = "待系统设置批准登录项"
        } else {
            isEnabled = false
            statusDescription = "未开启"
        }
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func enableLoginItem() {
        if isRunningFromAppBundle() {
            do {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
                if SMAppService.mainApp.status == .enabled {
                    removeLaunchAgentIfPresent()
                    return
                }
            } catch {
                // Fall back to LaunchAgent for ad-hoc CLT builds.
            }
            writeLaunchAgent(appBundlePath: Bundle.main.bundleURL.path)
        }
    }

    private func disableLoginItem() {
        if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            try? SMAppService.mainApp.unregister()
        }
        removeLaunchAgentIfPresent()
    }

    private func isRunningFromAppBundle() -> Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.launchAgentLabel).plist")
    }

    private func writeLaunchAgent(appBundlePath: String) {
        let dir = launchAgentURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": Self.launchAgentLabel,
            "ProgramArguments": ["/usr/bin/open", "-a", appBundlePath],
            "RunAtLoad": true,
            "KeepAlive": false,
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
        }
    }

    private func removeLaunchAgentIfPresent() {
        if FileManager.default.fileExists(atPath: launchAgentURL.path) {
            try? FileManager.default.removeItem(at: launchAgentURL)
        }
    }
}
#endif
