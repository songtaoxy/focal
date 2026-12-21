import Foundation

/// Port abstracting speech transcription/refinement transports (e.g., `DeepSeekASRClient` or test mocks).
public protocol SpeechTranscriptionPort: Sendable {
    func transcribe(_ request: DeepSeekASRRequest) async throws -> DeepSeekASRResult
}

extension DeepSeekASRClient: SpeechTranscriptionPort {}

/// Deterministic state machine states for hybrid on-device + cloud voice capture.
public enum VoiceCaptureState: Sendable, Equatable {
    case idle, recording, transcribingLocal, refiningCloud
    case completed(VoiceCaptureResult)
    case failed(reason: String)

    public var phaseName: String {
        switch self {
        case .idle: "idle"
        case .recording: "recording"
        case .transcribingLocal: "transcribingLocal"
        case .refiningCloud: "refiningCloud"
        case .completed: "completed"
        case .failed: "failed"
        }
    }
}

/// Errors thrown when callers perform illegal transitions on `HybridVoiceCoordinator`.
public enum VoiceCaptureStateError: Error, Sendable, Equatable {
    case invalidTransition(from: String, to: String)
}

/// Outcome of a hybrid voice capture preserving the raw local transcript alongside optional cloud refinement.
public struct VoiceCaptureResult: Sendable, Equatable, Codable {
    public let rawTranscript: String
    public let refinedTranscript: String
    public let mergedTranscript: String
    public let candidateTitle: String?
    public let tags: [String]
    public let due: String?
    public let estimatedMinutes: Int?
    public let confidence: Double?
    public let model: String
    public let usedCloudRefinement: Bool
    public let circuitBreakerSkipped: Bool
    public let skipReason: String?
    public let fallbackReason: String?
    public let durationSeconds: Double?

    public init(
        rawTranscript: String, refinedTranscript: String, mergedTranscript: String,
        candidateTitle: String? = nil, tags: [String] = [], due: String? = nil,
        estimatedMinutes: Int? = nil, confidence: Double? = nil, model: String,
        usedCloudRefinement: Bool, circuitBreakerSkipped: Bool,
        skipReason: String? = nil, fallbackReason: String? = nil, durationSeconds: Double? = nil
    ) {
        self.rawTranscript = rawTranscript
        self.refinedTranscript = refinedTranscript
        self.mergedTranscript = mergedTranscript
        self.candidateTitle = candidateTitle
        self.tags = tags
        self.due = due
        self.estimatedMinutes = estimatedMinutes
        self.confidence = confidence
        self.model = model
        self.usedCloudRefinement = usedCloudRefinement
        self.circuitBreakerSkipped = circuitBreakerSkipped
        self.skipReason = skipReason
        self.fallbackReason = fallbackReason
        self.durationSeconds = durationSeconds
    }
}

/// Actor coordinating hybrid voice capture: preserves local raw transcript, invokes cloud ASR refinement
/// when privacy checks pass, and enforces zero-egress circuit-breaking for `#private`/`@local`/`isPrivate`.
public actor HybridVoiceCoordinator {
    private let remoteASR: any SpeechTranscriptionPort
    private let circuitBreaker: PrivacyCircuitBreaker
    public private(set) var state: VoiceCaptureState = .idle
    public private(set) var stateHistory: [VoiceCaptureState] = [.idle]

    public init(remoteASR: any SpeechTranscriptionPort, circuitBreaker: PrivacyCircuitBreaker = PrivacyCircuitBreaker()) {
        self.remoteASR = remoteASR
        self.circuitBreaker = circuitBreaker
    }

    public init(deepSeekASRClient: DeepSeekASRClient, circuitBreaker: PrivacyCircuitBreaker = PrivacyCircuitBreaker()) {
        self.remoteASR = deepSeekASRClient
        self.circuitBreaker = circuitBreaker
    }

    public func beginRecording() throws {
        switch state {
        case .idle, .completed, .failed: transition(to: .recording)
        case .recording, .transcribingLocal, .refiningCloud:
            throw VoiceCaptureStateError.invalidTransition(from: state.phaseName, to: "recording")
        }
    }

    public func markTranscribingLocal() throws {
        switch state {
        case .idle, .recording: transition(to: .transcribingLocal)
        case .transcribingLocal, .refiningCloud, .completed, .failed:
            throw VoiceCaptureStateError.invalidTransition(from: state.phaseName, to: "transcribingLocal")
        }
    }

    public func fail(reason: String) { transition(to: .failed(reason: reason)) }
    public func cancel() { transition(to: .idle) }

    public func reset() {
        state = .idle
        stateHistory = [.idle]
    }

    /// Finalizes local transcription and optionally refines via cloud ASR.
    /// Private markers (`#private`, `@local`, `isPrivate`) skip cloud dispatch completely and return `rawTranscript`.
    public func finalizeCapture(
        rawTranscript: String, audioData: Data, mimeType: String = "audio/wav",
        fileName: String = "capture.wav", language: String? = "zh", tags: [String] = [],
        isPrivate: Bool = false, systemPrefixID: String = PromptPrefixRegistry.asrRefineID
    ) async -> VoiceCaptureResult {
        switch state {
        case .transcribingLocal, .refiningCloud: break
        default: transition(to: .transcribingLocal)
        }

        let privacyMarkers = TriageProposalDecoder.extractPrivacyMarkers(from: rawTranscript, tags: tags)
        let localTags = Self.mergeTags(tags + privacyMarkers)

        do {
            try circuitBreaker.ensureAllowed(text: rawTranscript, tags: tags, isPrivate: isPrivate)
        } catch {
            return completeLocal(rawTranscript: rawTranscript, tags: localTags, skipped: true, skipReason: Self.privacyReason(error), fallbackReason: nil)
        }

        transition(to: .refiningCloud)
        let request = DeepSeekASRRequest(
            audioData: audioData, mimeType: mimeType, fileName: fileName, language: language,
            transcriptHint: rawTranscript, tags: tags, isPrivate: isPrivate, systemPrefixID: systemPrefixID
        )
        do {
            let asrResult = try await remoteASR.transcribe(request)
            let merged = Self.mergeCloudResult(rawTranscript: rawTranscript, baseTags: localTags, asrResult: asrResult)
            transition(to: .completed(merged))
            return merged
        } catch let error as AIPrivacyError {
            return completeLocal(rawTranscript: rawTranscript, tags: localTags, skipped: true, skipReason: Self.privacyReason(error), fallbackReason: nil)
        } catch {
            return completeLocal(rawTranscript: rawTranscript, tags: localTags, skipped: false, skipReason: nil, fallbackReason: Self.redactedErrorReason(error))
        }
    }

    private func completeLocal(
        rawTranscript: String, tags: [String], skipped: Bool, skipReason: String?, fallbackReason: String?
    ) -> VoiceCaptureResult {
        let result = VoiceCaptureResult(
            rawTranscript: rawTranscript, refinedTranscript: rawTranscript, mergedTranscript: rawTranscript,
            tags: tags, model: "local-only", usedCloudRefinement: false,
            circuitBreakerSkipped: skipped, skipReason: skipReason, fallbackReason: fallbackReason
        )
        transition(to: .completed(result))
        return result
    }

    private func transition(to next: VoiceCaptureState) {
        state = next
        stateHistory.append(next)
    }

    private static func privacyReason(_ error: Error) -> String {
        if case AIPrivacyError.circuitBreakerTripped(let reason) = error { return reason }
        return "privacy policy triggered"
    }

    private static func mergeCloudResult(rawTranscript: String, baseTags: [String], asrResult: DeepSeekASRResult) -> VoiceCaptureResult {
        let parsed = decodeStructuredRefinement(from: asrResult.text)
        let candidate = (parsed?.refinedText ?? asrResult.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let refined = candidate.isEmpty ? rawTranscript : candidate
        let merged = preserveAnchor(in: refined, from: rawTranscript)
        return VoiceCaptureResult(
            rawTranscript: rawTranscript, refinedTranscript: refined, mergedTranscript: merged,
            candidateTitle: parsed?.candidateTitle, tags: mergeTags(baseTags + (parsed?.tags ?? [])),
            due: parsed?.due, estimatedMinutes: parsed?.estimatedMinutes, confidence: parsed?.confidence,
            model: asrResult.model, usedCloudRefinement: true, circuitBreakerSkipped: false,
            durationSeconds: asrResult.durationSeconds
        )
    }

    private static func decodeStructuredRefinement(from text: String) -> ASRRefinementPayload? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ASRRefinementPayload.self, from: data)
    }

    private static func preserveAnchor(in refined: String, from raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\^[0-9a-z]{6}\b"#),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
              let range = Range(match.range, in: raw)
        else { return refined }
        let anchor = String(raw[range])
        return refined.contains(anchor) ? refined : "\(refined) \(anchor)"
    }

    private static func mergeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private static func redactedErrorReason(_ error: Error) -> String {
        guard let clientError = error as? DeepSeekClientError else { return "cloud ASR unavailable" }
        return switch clientError {
        case .missingAPIKey: "missing API key"
        case .invalidEndpoint: "invalid endpoint"
        case .emptyAudioPayload: "empty audio payload"
        case .httpError(let statusCode): "HTTP \(statusCode)"
        case .decodingFailed(let reason): reason
        }
    }
}

private struct ASRRefinementPayload: Decodable, Sendable {
    let refinedText: String?
    let candidateTitle: String?
    let tags: [String]?
    let due: String?
    let estimatedMinutes: Int?
    let confidence: Double?
}
