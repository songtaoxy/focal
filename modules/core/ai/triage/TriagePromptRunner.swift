import Foundation

/// Headless batch triage runner built solely on `AIProviderPort` and `PrivacyCircuitBreaker`.
/// Enforces zero outbound network dispatch for `#private` / `@local` / `isPrivate` items.
public struct TriagePromptRunner: Sendable {
    private let provider: any AIProviderPort
    private let circuitBreaker: PrivacyCircuitBreaker
    private let systemPrefixID: String

    public init(
        provider: any AIProviderPort,
        circuitBreaker: PrivacyCircuitBreaker = PrivacyCircuitBreaker(),
        systemPrefixID: String = PromptPrefixRegistry.triageThinkingID
    ) {
        self.provider = provider
        self.circuitBreaker = circuitBreaker
        self.systemPrefixID = systemPrefixID
    }

    /// Runs structured batch triage on allowed items while recording privacy-blocked items locally.
    public func run(items: [TriageInputItem]) async throws -> InboxTriageBatch {
        guard !items.isEmpty else {
            return InboxTriageBatch(proposals: [], circuitBreakerSkipped: [], model: nil)
        }

        var allowedItems: [TriageInputItem] = []
        var skippedItems: [TriageSkippedItem] = []

        for item in items {
            do {
                try circuitBreaker.ensureAllowed(
                    text: item.originalLine,
                    tags: item.tags,
                    isPrivate: item.isPrivate
                )
                allowedItems.append(item)
            } catch let error as AIPrivacyError {
                guard case .circuitBreakerTripped(let reason) = error else { throw error }
                let propagated = TriageProposalDecoder.extractPrivacyMarkers(
                    from: item.originalLine,
                    tags: item.tags
                )
                skippedItems.append(
                    TriageSkippedItem(
                        anchorID: item.anchorID,
                        originalLine: item.originalLine,
                        reason: reason,
                        propagatedTags: propagated
                    )
                )
            }
        }

        guard !allowedItems.isEmpty else {
            return InboxTriageBatch(
                proposals: [],
                circuitBreakerSkipped: skippedItems,
                model: nil
            )
        }

        let payloadText = try encodePromptPayload(for: allowedItems)
        let allowedTags = allowedItems.flatMap(\.tags)
        let request = AIExtractionRequest(
            mode: .thinking,
            text: payloadText,
            tags: allowedTags,
            systemPrefixID: systemPrefixID,
            isPrivate: false
        )

        let result = try await provider.extract(request)
        let decoded = try TriageProposalDecoder.decode(
            result.rawJSON,
            sourceItems: allowedItems,
            model: result.model
        )
        return InboxTriageBatch(
            proposals: decoded.proposals,
            circuitBreakerSkipped: skippedItems,
            model: decoded.model ?? result.model
        )
    }

    private func encodePromptPayload(for items: [TriageInputItem]) throws -> String {
        let payload = TriagePromptPayload(
            items: items.map {
                TriagePromptPayload.Entry(
                    anchorID: $0.anchorID,
                    line: $0.originalLine,
                    tags: $0.tags
                )
            }
        )
        let data = try JSONEncoder().encode(payload)
        guard let text = String(data: data, encoding: .utf8) else {
            throw TriageJSONError.invalidUTF8
        }
        return text
    }
}

private struct TriagePromptPayload: Encodable, Sendable {
    struct Entry: Encodable, Sendable {
        let anchorID: String?
        let line: String
        let tags: [String]
    }

    let items: [Entry]
}
