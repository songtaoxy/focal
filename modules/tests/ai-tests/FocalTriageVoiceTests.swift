import Foundation
import Testing
@testable import FocalCore

private actor MockTriageHTTPTransport: URLSessionHTTPTransportPort {
    private(set) var callCount: Int = 0
    private(set) var capturedBodies: [String] = []
    private let handler: @Sendable (URLRequest) throws -> HTTPTransportResponse

    init(handler: @escaping @Sendable (URLRequest) throws -> HTTPTransportResponse) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        callCount += 1
        if let body = request.httpBody, let text = String(data: body, encoding: .utf8) {
            capturedBodies.append(text)
        }
        return try handler(request)
    }
}

private actor MockSpeechTranscription: SpeechTranscriptionPort {
    private(set) var callCount: Int = 0
    private(set) var capturedHints: [String?] = []
    private let handler: @Sendable (DeepSeekASRRequest) throws -> DeepSeekASRResult

    init(handler: @escaping @Sendable (DeepSeekASRRequest) throws -> DeepSeekASRResult) {
        self.handler = handler
    }

    func transcribe(_ request: DeepSeekASRRequest) async throws -> DeepSeekASRResult {
        callCount += 1
        capturedHints.append(request.transcriptHint)
        return try handler(request)
    }
}

@Suite("Focal M3 Triage Proposals & Hybrid Voice Contracts")
struct FocalTriageVoiceTests {
    @Test("TriageProposalDecoder parses strict schema JSON, infers action, and propagates anchor + privacy tags")
    func strictJSONDecodingAndPropagation() throws {
        let json = #"""
        {
          "items": [
            {
              "anchorID": "ab12cd",
              "suggestedArea": "areas/work/focal.md",
              "suggestedProject": "focal",
              "suggestedSection": "Next Actions",
              "priority": "p1",
              "subtasks": ["Draft contract", "Add tests"],
              "tags": ["swift", "m3"],
              "riskFlag": "tight deadline",
              "rationale": "Core M3 contract unblocks UI integration."
            }
          ]
        }
        """#
        let source = TriageInputItem(
            anchorID: "ab12cd",
            originalLine: "- [ ] Build triage contract #private ^ab12cd",
            tags: ["#private"]
        )
        let batch = try TriageProposalDecoder.decode(json, sourceItems: [source], model: "deepseek-reasoner")
        #expect(batch.model == "deepseek-reasoner")
        #expect(batch.proposals.count == 1)

        let proposal = batch.proposals[0]
        #expect(proposal.anchorID == "ab12cd")
        #expect(proposal.action == .decompose)
        #expect(proposal.priority == "p1")
        #expect(proposal.subtasks == ["Draft contract", "Add tests"])
        #expect(proposal.propagatesPrivacy)
        #expect(proposal.tags.contains("#private"))
        #expect(proposal.diff.originalLine == source.originalLine)
        #expect(proposal.diff.targetLine.contains("#private"))
        #expect(proposal.diff.targetLine.hasSuffix("^ab12cd"))
        #expect(proposal.diff.isChanged)
    }

    @Test("TriageProposalDecoder rejects malformed, empty, missing-field, unexpected-key, and invalid-enum JSON")
    func strictJSONRejections() {
        let cases: [String] = [
            "   ",
            "not json at all",
            #"```json {"items":[]} ```"#,
            #"{"unexpected":[]}"#,
            #"{}"#,
            #"{"items":[{"suggestedArea":"a","suggestedProject":"p","suggestedSection":"s","rationale":"r","extra":1}]}"#,
            #"{"items":[{"suggestedArea":"a","suggestedProject":"p","suggestedSection":"s","rationale":"r","priority":"p9"}]}"#,
            #"{"items":[{"suggestedArea":"a","suggestedProject":"p","suggestedSection":"s","rationale":"r","action":"delete"}]}"#,
            #"{"items":[{"suggestedArea":"a","suggestedProject":"p","rationale":"r"}]}"#,
            #"{"items":[{"suggestedArea":"a","suggestedProject":"p","suggestedSection":"s","rationale":"r","tags":[123]}]}"#,
        ]
        for payload in cases {
            do {
                _ = try TriageProposalDecoder.decode(payload)
                Issue.record("Expected TriageJSONError for payload: \(payload)")
            } catch is TriageJSONError {
                // expected
            } catch {
                Issue.record("Unexpected error type \(error) for payload: \(payload)")
            }
        }
    }

    @Test("TriagePromptRunner blocks all-private batch with zero transport calls")
    func allPrivateBatchZeroBytes() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "test-key"])
        let transport = MockTriageHTTPTransport { _ in
            HTTPTransportResponse(statusCode: 200, body: Data("{}".utf8))
        }
        let provider = DeepSeekProviderAdapter(keychainVault: vault, transport: transport)
        let runner = TriagePromptRunner(provider: provider)

        let items = [
            TriageInputItem(anchorID: "111aaa", originalLine: "- [ ] Secret tax audit #private ^111aaa"),
            TriageInputItem(anchorID: "222bbb", originalLine: "- [ ] Rotate local cert @LOCAL ^222bbb"),
            TriageInputItem(anchorID: "333ccc", originalLine: "- [ ] Medical note ^333ccc", isPrivate: true),
        ]
        let batch = try await runner.run(items: items)
        #expect(await transport.callCount == 0)
        #expect(batch.proposals.isEmpty)
        #expect(batch.skippedCount == 3)
        #expect(batch.hasPrivacySkips)
        #expect(batch.circuitBreakerSkipped[0].propagatedTags == ["#private"])
        #expect(batch.circuitBreakerSkipped[1].propagatedTags == ["@local"])
        #expect(!batch.circuitBreakerSkipped[0].reason.contains("tax audit"))
    }

    @Test("TriagePromptRunner isolates private items in mixed batch and forwards only public items")
    func mixedBatchIsolatesPrivateItems() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "test-key"])
        let responseBody = #"""
        {"choices":[{"message":{"content":"{\"items\":[{\"anchorID\":\"pub123\",\"action\":\"move\",\"suggestedArea\":\"areas/work/focal.md\",\"suggestedProject\":\"focal\",\"suggestedSection\":\"Inbox\",\"tags\":[\"docs\"],\"rationale\":\"Public docs task.\"}]}"}}]}
        """#
        let transport = MockTriageHTTPTransport { _ in
            HTTPTransportResponse(statusCode: 200, body: Data(responseBody.utf8))
        }
        let provider = DeepSeekProviderAdapter(keychainVault: vault, transport: transport)
        let runner = TriagePromptRunner(provider: provider)

        let items = [
            TriageInputItem(anchorID: "prv999", originalLine: "- [ ] Payroll numbers #private ^prv999", tags: ["#private"]),
            TriageInputItem(anchorID: "pub123", originalLine: "- [ ] Update README ^pub123"),
        ]
        let batch = try await runner.run(items: items)
        #expect(await transport.callCount == 1)
        let bodies = await transport.capturedBodies
        #expect(bodies.count == 1)
        #expect(!bodies[0].contains("Payroll"))
        #expect(!bodies[0].contains("prv999"))
        #expect(bodies[0].contains("pub123"))

        #expect(batch.skippedCount == 1)
        #expect(batch.circuitBreakerSkipped[0].anchorID == "prv999")
        #expect(batch.proposals.count == 1)
        #expect(batch.proposals[0].anchorID == "pub123")
        #expect(batch.proposals[0].diff.targetLine.contains("^pub123"))
        #expect(batch.proposals[0].diff.targetLine.contains("@docs"))
    }

    @Test("HybridVoiceCoordinator refines allowed speech, merges structured JSON, and preserves anchors")
    func hybridVoiceRefinementAndStateMachine() async throws {
        let refinedJSON = #"""
        {"refinedText":"Ship M3 voice contract by Friday","candidateTitle":"Ship M3 voice contract","tags":["voice","m3"],"due":"2026-12-25","estimatedMinutes":45,"confidence":0.94}
        """#
        let mockASR = MockSpeechTranscription { _ in
            DeepSeekASRResult(text: refinedJSON, model: "deepseek-asr-v1", durationSeconds: 3.2)
        }
        let coordinator = HybridVoiceCoordinator(remoteASR: mockASR)
        try await coordinator.beginRecording()
        try await coordinator.markTranscribingLocal()

        let raw = "uh ship M3 voice contract by Friday ^v01abc"
        let result = await coordinator.finalizeCapture(
            rawTranscript: raw,
            audioData: Data([0x01, 0x02, 0x03]),
            tags: ["capture"]
        )

        #expect(await mockASR.callCount == 1)
        #expect(result.rawTranscript == raw)
        #expect(result.refinedTranscript == "Ship M3 voice contract by Friday")
        #expect(result.mergedTranscript == "Ship M3 voice contract by Friday ^v01abc")
        #expect(result.candidateTitle == "Ship M3 voice contract")
        #expect(result.tags == ["capture", "voice", "m3"])
        #expect(result.due == "2026-12-25")
        #expect(result.estimatedMinutes == 45)
        #expect(result.confidence == 0.94)
        #expect(result.usedCloudRefinement)
        #expect(!result.circuitBreakerSkipped)
        #expect(result.durationSeconds == 3.2)

        let phases = await coordinator.stateHistory.map(\.phaseName)
        #expect(phases == ["idle", "recording", "transcribingLocal", "refiningCloud", "completed"])
    }

    @Test("HybridVoiceCoordinator skips cloud ASR for #private/@local with zero bytes and falls back on network error")
    func hybridVoicePrivacyBreakerAndFallback() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "test-key"])
        let transport = MockTriageHTTPTransport { _ in
            HTTPTransportResponse(statusCode: 503, body: Data("unavailable".utf8))
        }
        let client = DeepSeekASRClient(keychainVault: vault, transport: transport)
        let coordinator = HybridVoiceCoordinator(deepSeekASRClient: client)

        let privateRaw = "Confidential bank transfer #private"
        try await coordinator.beginRecording()
        let skipped = await coordinator.finalizeCapture(
            rawTranscript: privateRaw,
            audioData: Data([0x0A, 0x0B]),
            tags: []
        )
        #expect(await transport.callCount == 0)
        #expect(skipped.circuitBreakerSkipped)
        #expect(!skipped.usedCloudRefinement)
        #expect(skipped.rawTranscript == privateRaw)
        #expect(skipped.refinedTranscript == privateRaw)
        #expect(skipped.mergedTranscript == privateRaw)
        #expect(skipped.tags.contains("#private"))
        #expect(!(skipped.skipReason ?? "").contains("bank transfer"))
        let skippedPhases = await coordinator.stateHistory.map(\.phaseName)
        #expect(skippedPhases == ["idle", "recording", "transcribingLocal", "completed"])

        await coordinator.reset()
        let localRaw = "Plan sprint review tomorrow"
        let fallback = await coordinator.finalizeCapture(
            rawTranscript: localRaw,
            audioData: Data([0x0A, 0x0B])
        )
        #expect(await transport.callCount == 1)
        #expect(!fallback.circuitBreakerSkipped)
        #expect(!fallback.usedCloudRefinement)
        #expect(fallback.rawTranscript == localRaw)
        #expect(fallback.mergedTranscript == localRaw)
        #expect(fallback.fallbackReason == "HTTP 503")
    }

    @Test("HybridVoiceCoordinator enforces invalid transitions and supports cancel/fail/reset")
    func hybridVoiceStateErrors() async throws {
        let mockASR = MockSpeechTranscription { _ in
            DeepSeekASRResult(text: "Cleaned text", model: "mock")
        }
        let coordinator = HybridVoiceCoordinator(remoteASR: mockASR)
        try await coordinator.beginRecording()
        do {
            try await coordinator.beginRecording()
            Issue.record("Expected invalidTransition when already recording")
        } catch let error as VoiceCaptureStateError {
            #expect(error == .invalidTransition(from: "recording", to: "recording"))
        }
        await coordinator.fail(reason: "microphone denied")
        #expect(await coordinator.state == .failed(reason: "microphone denied"))
        await coordinator.cancel()
        #expect(await coordinator.state == .idle)
    }
}
