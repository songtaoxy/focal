import Foundation

/// Routing mode for built-in AI requests (`modules/core/ai/`).
public enum AIMode: String, Sendable, Equatable, Hashable, Codable {
    case fastJSON
    case thinking
    case asrRefine
}

/// Request payload dispatched to an AI capability provider.
public struct AIExtractionRequest: Sendable, Equatable, Codable {
    public let mode: AIMode
    public let text: String
    public let tags: [String]
    public let systemPrefixID: String
    public let isPrivate: Bool

    public init(
        mode: AIMode,
        text: String,
        tags: [String] = [],
        systemPrefixID: String,
        isPrivate: Bool = false
    ) {
        self.mode = mode
        self.text = text
        self.tags = tags
        self.systemPrefixID = systemPrefixID
        self.isPrivate = isPrivate
    }

    public var tripsPrivacyCircuitBreaker: Bool {
        if isPrivate { return true }
        for tag in tags where InlineMeta.privacyMarkers.contains(tag.lowercased()) {
            return true
        }
        let lower = text.lowercased()
        return lower.contains("#private") || lower.contains("@local")
    }
}

/// Structured result emitted by an AI provider adapter.
public struct AIExtractionResult: Sendable, Equatable, Codable {
    public let rawJSON: String
    public let model: String
    public let mode: AIMode

    public init(rawJSON: String, model: String, mode: AIMode) {
        self.rawJSON = rawJSON
        self.model = model
        self.mode = mode
    }
}

/// Hard error thrown when a private task attempts to cross a network boundary.
public enum AIPrivacyError: Error, Sendable, Equatable {
    case circuitBreakerTripped(reason: String)
}

/// Contract for pluggable AI providers (DeepSeek, local MLX, mocks).
public protocol AIProviderPort: Sendable {
    func extract(_ request: AIExtractionRequest) async throws -> AIExtractionResult
}
