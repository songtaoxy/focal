#if os(iOS)
import Combine
import Foundation
import UIKit

/// Lightweight signal emitted when the system pasteboard increments with textual availability.
struct PasteboardWakeSignal: Sendable, Equatable {
    let changeCount: Int
    let hasStringPayload: Bool
    let detectedAt: Date
}

/// Sub-0.05ms pasteboard wake probe reading only `changeCount` and `hasStrings` on `@MainActor`.
/// Never reads `.string`, `.strings`, or large item payloads on the main thread.
@MainActor
final class PasteboardWakeDetector: ObservableObject {
    @Published private(set) var pendingSignal: PasteboardWakeSignal?
    private var lastObservedChangeCount: Int

    init(initialChangeCount: Int? = nil) {
        self.lastObservedChangeCount = initialChangeCount ?? UIPasteboard.general.changeCount
    }

    /// Checks whether the pasteboard changed since the last observation without reading text bodies.
    @discardableResult
    func probe() -> PasteboardWakeSignal? {
        let board = UIPasteboard.general
        let currentCount = board.changeCount
        guard currentCount != lastObservedChangeCount else {
            return nil
        }
        lastObservedChangeCount = currentCount
        guard board.hasStrings else {
            return nil
        }
        let signal = PasteboardWakeSignal(
            changeCount: currentCount,
            hasStringPayload: true,
            detectedAt: Date()
        )
        pendingSignal = signal
        return signal
    }

    func acknowledge() {
        pendingSignal = nil
    }
}
#endif
