import FocalCore
import Foundation

#if os(iOS)
import CoreHaptics
import UIKit
#endif

/// Semantic haptic events used across Focal controls.
public enum FocalHapticEvent: String, Sendable, CaseIterable {
    case selectionTick
    case statusTodo
    case statusDoing
    case statusBlocked
    case statusDone
    case statusCanceled
    case softImpact
    case warning
}

/// Pure haptic envelope descriptor testable across macOS and iOS hosts.
public struct FocalHapticEnvelope: Sendable, Equatable, Hashable {
    public let intensity: Float
    public let sharpness: Float
    public let duration: Double

    public init(intensity: Float, sharpness: Float, duration: Double) {
        self.intensity = intensity
        self.sharpness = sharpness
        self.duration = duration
    }
}

/// Cross-platform haptic feedback facade using CoreHaptics on iOS and no-op on macOS.
public enum FocalHaptics: Sendable {
    public static func event(for status: TaskStatus) -> FocalHapticEvent {
        switch status {
        case .todo: return .statusTodo
        case .doing: return .statusDoing
        case .blocked: return .statusBlocked
        case .done: return .statusDone
        case .canceled: return .statusCanceled
        }
    }

    public static func envelope(for event: FocalHapticEvent) -> FocalHapticEnvelope {
        switch event {
        case .selectionTick:
            return FocalHapticEnvelope(intensity: 0.42, sharpness: 0.68, duration: 0.02)
        case .statusTodo:
            return FocalHapticEnvelope(intensity: 0.36, sharpness: 0.42, duration: 0.03)
        case .statusDoing:
            return FocalHapticEnvelope(intensity: 0.58, sharpness: 0.62, duration: 0.04)
        case .statusBlocked:
            return FocalHapticEnvelope(intensity: 0.82, sharpness: 0.78, duration: 0.08)
        case .statusDone:
            return FocalHapticEnvelope(intensity: 0.72, sharpness: 0.52, duration: 0.06)
        case .statusCanceled:
            return FocalHapticEnvelope(intensity: 0.45, sharpness: 0.30, duration: 0.05)
        case .softImpact:
            return FocalHapticEnvelope(intensity: 0.50, sharpness: 0.35, duration: 0.03)
        case .warning:
            return FocalHapticEnvelope(intensity: 0.88, sharpness: 0.84, duration: 0.09)
        }
    }

    public static func envelope(forStatus status: TaskStatus) -> FocalHapticEnvelope {
        envelope(for: event(for: status))
    }

    @MainActor
    public static func prepare() {
        #if os(iOS)
        IOSCoreHapticsDriver.shared.prepare()
        #endif
    }

    @MainActor
    public static func play(_ event: FocalHapticEvent) {
        #if os(iOS)
        IOSCoreHapticsDriver.shared.play(event)
        #endif
    }

    @MainActor
    public static func playSelectionTick() {
        play(.selectionTick)
    }

    @MainActor
    public static func playStatusChange(to status: TaskStatus) {
        play(event(for: status))
    }
}

#if os(iOS)
@MainActor
private final class IOSCoreHapticsDriver {
    static let shared = IOSCoreHapticsDriver()

    private var engine: CHHapticEngine?
    private let selectionGenerator = UISelectionFeedbackGenerator()
    private let impactGenerator = UIImpactFeedbackGenerator(style: .light)
    private let notificationGenerator = UINotificationFeedbackGenerator()

    private init() {}

    func prepare() {
        selectionGenerator.prepare()
        impactGenerator.prepare()
        notificationGenerator.prepare()

        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            engine = try? CHHapticEngine()
            engine?.isAutoShutdownEnabled = true
        }
        try? engine?.start()
    }

    func play(_ event: FocalHapticEvent) {
        let env = FocalHaptics.envelope(for: event)
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            playFallback(event)
            return
        }

        prepare()
        guard let engine else {
            playFallback(event)
            return
        }

        let parameters = [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: env.intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: env.sharpness),
        ]
        let hapticEvent = CHHapticEvent(
            eventType: env.duration <= 0.04 ? .hapticTransient : .hapticContinuous,
            parameters: parameters,
            relativeTime: 0,
            duration: env.duration
        )

        do {
            let pattern = try CHHapticPattern(events: [hapticEvent], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            playFallback(event)
        }
    }

    private func playFallback(_ event: FocalHapticEvent) {
        switch event {
        case .selectionTick:
            selectionGenerator.selectionChanged()
        case .statusDone:
            notificationGenerator.notificationOccurred(.success)
        case .statusBlocked, .warning:
            notificationGenerator.notificationOccurred(.warning)
        case .statusTodo, .statusDoing, .statusCanceled, .softImpact:
            impactGenerator.impactOccurred()
        }
    }
}
#endif
