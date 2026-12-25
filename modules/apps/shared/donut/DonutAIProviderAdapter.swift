import Foundation
import FocalCore
import DonutKit

/// Adapts `DonutRuntimeEngine` to `FocalCore.AIProviderPort` with strict privacy circuit-breaking.
public struct DonutAIProviderAdapter: AIProviderPort, Sendable {
    private let engine: DonutRuntimeEngine
    private let allowLocalForPrivate: Bool
    private let prefixRegistry: PromptPrefixRegistry
    private let circuitBreaker: FocalCore.PrivacyCircuitBreaker

    public init(
        engine: DonutRuntimeEngine,
        allowLocalForPrivate: Bool = false,
        prefixRegistry: PromptPrefixRegistry = .defaultRegistry,
        circuitBreaker: FocalCore.PrivacyCircuitBreaker = FocalCore.PrivacyCircuitBreaker()
    ) {
        self.engine = engine
        self.allowLocalForPrivate = allowLocalForPrivate
        self.prefixRegistry = prefixRegistry
        self.circuitBreaker = circuitBreaker
    }

    public func extract(_ request: AIExtractionRequest) async throws -> AIExtractionResult {
        let prefix = try prefixRegistry.resolve(id: request.systemPrefixID, expectedMode: request.mode)
        let isPrivate = request.tripsPrivacyCircuitBreaker
        if isPrivate && !allowLocalForPrivate {
            try circuitBreaker.ensureAllowed(request)
        }

        let (slot, localOnly, effort) = routingParameters(for: request.mode, isPrivate: isPrivate)
        let chatRequest = DonutChatRequest(
            hostAppID: DonutHostID.focal.rawValue,
            slot: slot,
            messages: [
                DonutMessage(role: .system, content: prefix.content),
                DonutMessage(role: .user, content: request.text),
            ],
            responseFormat: .jsonObject,
            privacyTags: Set(request.tags),
            localOnly: localOnly,
            thinkingEffort: effort
        )

        do {
            let response = try await engine.chat(chatRequest)
            return AIExtractionResult(rawJSON: response.content, model: response.modelID, mode: request.mode)
        } catch {
            if isPrivate {
                throw AIPrivacyError.circuitBreakerTripped(reason: error.localizedDescription)
            }
            throw error
        }
    }

    private func routingParameters(
        for mode: AIMode,
        isPrivate: Bool
    ) -> (DonutSlot, Bool, DonutThinkingEffort?) {
        if isPrivate {
            return (.local, true, nil)
        }
        switch mode {
        case .fastJSON:
            return (.fast, false, nil)
        case .thinking:
            return (.reasoning, false, .medium)
        case .asrRefine:
            return (.balanced, false, nil)
        }
    }
}
