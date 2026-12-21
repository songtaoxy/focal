#if os(macOS)
import Foundation

/// Portable keyboard shortcut descriptor decoupled from Carbon/CGEventTap APIs.
public struct QuickHUDHotKeyChord: Sendable, Equatable, Hashable {
    public let key: String
    public let command: Bool
    public let shift: Bool
    public let option: Bool
    public let control: Bool

    public init(
        key: String,
        command: Bool = false,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public static let shiftCommandSpace = QuickHUDHotKeyChord(
        key: "space",
        command: true,
        shift: true
    )

    public var displayString: String {
        var symbols = ""
        if control { symbols += "⌃" }
        if option { symbols += "⌥" }
        if shift { symbols += "⇧" }
        if command { symbols += "⌘" }
        let formattedKey = key.lowercased() == "space" ? "Space" : key.uppercased()
        return symbols + formattedKey
    }
}

/// Port for registering an optional system-wide hotkey to toggle QuickHUD.
@MainActor
public protocol QuickHUDHotKeyPort: AnyObject {
    var isRegistered: Bool { get }
    var activeChord: QuickHUDHotKeyChord? { get }

    @discardableResult
    func register(
        chord: QuickHUDHotKeyChord,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> Bool

    func unregister()
}

/// Default TCC-safe implementation that never installs CGEventTap or requests Accessibility permission.
/// Unsigned development builds rely on the in-app `⇧⌘Space` menu shortcut and `focal://capture` deep link.
@MainActor
public final class NoOpQuickHUDHotKeyPort: QuickHUDHotKeyPort {
    public private(set) var isRegistered: Bool = false
    public private(set) var activeChord: QuickHUDHotKeyChord?

    public init() {}

    @discardableResult
    public func register(
        chord: QuickHUDHotKeyChord,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> Bool {
        _ = handler
        activeChord = chord
        isRegistered = false
        return false
    }

    public func unregister() {
        activeChord = nil
        isRegistered = false
    }
}
#endif
