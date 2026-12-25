#if os(macOS)
import Carbon
import Foundation

/// Global Carbon hotkey manager dedicated to Desktop Clip (`⌥⇧S`),
/// decoupled from Focal QuickHUD (`⌘⇧Space`).
@MainActor
final class DesktopClipHotkeyController {
    private static let hotKeySignature: OSType = 0x4643_4C50 // "FCLP"
    private static let hotKeyID: UInt32 = 1

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var handlerRef: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?

    nonisolated(unsafe) private static weak var activeInstance: DesktopClipHotkeyController?

    private(set) var isRegistered: Bool = false

    func configure(enabled: Bool, onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
        if enabled {
            registerOptionShiftS()
        } else {
            unregister()
        }
    }

    func registerOptionShiftS() {
        guard hotKeyRef == nil else {
            isRegistered = true
            return
        }

        Self.activeInstance = self
        if handlerRef == nil {
            var eventType = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )
            let callback: EventHandlerUPP = { _, event, _ in
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr,
                      hkID.signature == DesktopClipHotkeyController.hotKeySignature,
                      hkID.id == DesktopClipHotkeyController.hotKeyID else {
                    return noErr
                }
                Task { @MainActor in
                    DesktopClipHotkeyController.activeInstance?.onTrigger?()
                }
                return noErr
            }
            InstallEventHandler(
                GetApplicationEventTarget(),
                callback,
                1,
                &eventType,
                nil,
                &handlerRef
            )
        }

        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        var ref: EventHotKeyRef?
        let modifiers = UInt32(optionKey | shiftKey)
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            modifiers,
            id,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRef = ref
            isRegistered = true
        } else {
            isRegistered = false
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        isRegistered = false
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }
}
#endif
