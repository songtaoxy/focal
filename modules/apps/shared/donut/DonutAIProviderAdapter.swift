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
        if isPrivate {
            if !allowLocalForPrivate {
                try circuitBreaker.ensureAllowed(request)
            }
            try await Self.validateLocalSlotEndpoint(router: engine.router)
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

    public static func isLoopbackEndpoint(_ url: URL) -> Bool {
        guard let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    /// Ensures the `.local` slot resolves strictly to a loopback endpoint (`127.0.0.1`, `localhost`, `::1`).
    public static func validateLocalSlotEndpoint(
        router: CapabilityRouter,
        preferredModel: DonutModelRef? = nil
    ) async throws {
        if let preferred = preferredModel,
           let provider = await router.provider(id: preferred.providerID) {
            guard provider.isLocalEndpoint, isLoopbackEndpoint(provider.baseURL) else {
                throw AIPrivacyError.circuitBreakerTripped(
                    reason: "local endpoint must be a loopback address (127.0.0.1/localhost/::1)"
                )
            }
            return
        }
        guard let localBinding = await router.binding(for: .local) else {
            throw AIPrivacyError.circuitBreakerTripped(
                reason: "no .local slot provider configured for private request"
            )
        }
        var foundLoopback = false
        for candidate in localBinding.orderedCandidates {
            if let provider = await router.provider(id: candidate.providerID) {
                guard provider.isLocalEndpoint, isLoopbackEndpoint(provider.baseURL) else {
                    throw AIPrivacyError.circuitBreakerTripped(
                        reason: "local slot endpoint must be a loopback address (127.0.0.1/localhost/::1)"
                    )
                }
                foundLoopback = true
            }
        }
        guard foundLoopback else {
            throw AIPrivacyError.circuitBreakerTripped(
                reason: "no valid loopback provider bound to .local slot"
            )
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
