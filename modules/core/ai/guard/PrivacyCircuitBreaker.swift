import Foundation

/// Zero-byte network boundary guard for `#private` / `@local` tasks.
/// Error descriptions deliberately omit task plaintext and secret values.
public struct PrivacyCircuitBreaker: Sendable {
    public init() {}

    /// Verifies that an `AIExtractionRequest` is permitted to leave the device.
    /// Throws `AIPrivacyError.circuitBreakerTripped` without echoing plaintext content.
    public func ensureAllowed(_ request: AIExtractionRequest) throws {
        guard request.tripsPrivacyCircuitBreaker else {
            return
        }
        throw AIPrivacyError.circuitBreakerTripped(
            reason: Self.redactedReason(
                isPrivate: request.isPrivate,
                tags: request.tags,
                text: request.text
            )
        )
    }

    /// Verifies raw text/tags/privacy flag (used by non-chat endpoints such as ASR).
    /// Throws `AIPrivacyError.circuitBreakerTripped` without echoing plaintext content.
    public func ensureAllowed(
        text: String,
        tags: [String] = [],
        isPrivate: Bool = false
    ) throws {
        let probe = AIExtractionRequest(
            mode: .fastJSON,
            text: text,
            tags: tags,
            systemPrefixID: "privacy-probe",
            isPrivate: isPrivate
        )
        try ensureAllowed(probe)
    }

    private static func redactedReason(
        isPrivate: Bool,
        tags: [String],
        text: String
    ) -> String {
        if isPrivate {
            return "private flag is enabled"
        }
        if tags.contains(where: { InlineMeta.privacyMarkers.contains($0.lowercased()) }) {
            return "privacy marker tag detected"
        }
        let lower = text.lowercased()
        if lower.contains("#private") {
            return "privacy token #private detected"
        }
        if lower.contains("@local") {
            return "privacy token @local detected"
        }
        return "privacy policy triggered"
    }
}
