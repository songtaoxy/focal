import Foundation
import Testing
@testable import FocalCore

private actor MockHTTPTransport: URLSessionHTTPTransportPort {
    private(set) var callCount: Int = 0
    private(set) var capturedRequests: [URLRequest] = []
    private let responseHandler: @Sendable (URLRequest) throws -> HTTPTransportResponse

    init(responseHandler: @escaping @Sendable (URLRequest) throws -> HTTPTransportResponse) {
        self.responseHandler = responseHandler
    }

    func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        callCount += 1
        capturedRequests.append(request)
        return try responseHandler(request)
    }
}

@Suite("Focal M3 Headless AI Engine & Privacy Circuit Breaker")
struct FocalAICoreTests {
    @Test("PrivacyCircuitBreaker blocks #private, @local, and isPrivate with zero outbound bytes")
    func privacyCircuitBreakerZeroBytes() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "test-key"])
        let transport = MockHTTPTransport { _ in
            HTTPTransportResponse(statusCode: 200, body: Data("{\"choices\":[]}".utf8))
        }
        let adapter = DeepSeekProviderAdapter(keychainVault: vault, transport: transport)

        let blockedRequests: [AIExtractionRequest] = [
            AIExtractionRequest(
                mode: .fastJSON,
                text: "Secret payroll note #private",
                systemPrefixID: PromptPrefixRegistry.captureFastJSONID
            ),
            AIExtractionRequest(
                mode: .thinking,
                text: "Device cert rotation @LOCAL",
                systemPrefixID: PromptPrefixRegistry.triageThinkingID
            ),
            AIExtractionRequest(
                mode: .fastJSON,
                text: "Plain sensitive note",
                tags: ["#Private"],
                systemPrefixID: PromptPrefixRegistry.captureFastJSONID
            ),
            AIExtractionRequest(
                mode: .fastJSON,
                text: "Local only task",
                tags: ["@local"],
                systemPrefixID: PromptPrefixRegistry.captureFastJSONID
            ),
            AIExtractionRequest(
                mode: .fastJSON,
                text: "Flagged confidential item",
                systemPrefixID: PromptPrefixRegistry.captureFastJSONID,
                isPrivate: true
            ),
        ]

        for req in blockedRequests {
            do {
                _ = try await adapter.extract(req)
                Issue.record("Expected AIPrivacyError.circuitBreakerTripped for blocked request")
            } catch let error as AIPrivacyError {
                guard case .circuitBreakerTripped(let reason) = error else {
                    Issue.record("Unexpected AIPrivacyError case: \(error)")
                    continue
                }
                #expect(!reason.contains("payroll"))
                #expect(!reason.contains("confidential"))
                #expect(!reason.contains("cert rotation"))
            }
        }

        let calls = await transport.callCount
        #expect(calls == 0)
    }

    @Test("DeepSeekProviderAdapter routes fastJSON and thinking modes with prefix cache")
    func dualModeRouting() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "sk-unit-test"])
        let transport = MockHTTPTransport { _ in
            let body = #"{"choices":[{"message":{"content":"{\"title\":\"Ship M3\"}"}}]}"#
            return HTTPTransportResponse(statusCode: 200, body: Data(body.utf8))
        }
        let adapter = DeepSeekProviderAdapter(keychainVault: vault, transport: transport)

        let fastRes = try await adapter.extract(
            AIExtractionRequest(
                mode: .fastJSON,
                text: "Ship M3 AI engine due:2026-12-25",
                systemPrefixID: PromptPrefixRegistry.captureFastJSONID
            )
        )
        #expect(fastRes.model == "deepseek-chat")
        #expect(fastRes.mode == .fastJSON)
        #expect(fastRes.rawJSON == "{\"title\":\"Ship M3\"}")

        let thinkRes = try await adapter.extract(
            AIExtractionRequest(
                mode: .thinking,
                text: "Triage inbox backlog into areas",
                systemPrefixID: PromptPrefixRegistry.triageThinkingID
            )
        )
        #expect(thinkRes.model == "deepseek-reasoner")
        #expect(thinkRes.mode == .thinking)

        let requests = await transport.capturedRequests
        #expect(requests.count == 2)

        let fastJSON = try JSONSerialization.jsonObject(with: try #require(requests[0].httpBody)) as? [String: Any]
        #expect(requests[0].url?.path == "/v1/chat/completions")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-unit-test")
        #expect(fastJSON?["model"] as? String == "deepseek-chat")
        #expect((fastJSON?["thinking"] as? [String: String])?["type"] == "disabled")
        #expect((fastJSON?["response_format"] as? [String: String])?["type"] == "json_object")

        let thinkJSON = try JSONSerialization.jsonObject(with: try #require(requests[1].httpBody)) as? [String: Any]
        #expect(thinkJSON?["model"] as? String == "deepseek-reasoner")
        #expect((thinkJSON?["thinking"] as? [String: String])?["type"] == "enabled")
        #expect(thinkJSON?["response_format"] == nil)
    }

    @Test("PromptPrefixRegistry validates built-in prefixes, rejects unknown IDs, and matches repo prompt files")
    func promptPrefixRegistryContract() throws {
        let registry = PromptPrefixRegistry.defaultRegistry
        #expect(registry.registeredIDs == [
            PromptPrefixRegistry.captureFastJSONID,
            PromptPrefixRegistry.triageThinkingID,
            PromptPrefixRegistry.asrRefineID,
        ])

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        for id in registry.registeredIDs {
            let entry = try registry.resolve(id: id)
            #expect(!entry.content.isEmpty)
            #expect(try registry.cachedContent(for: id) == entry.content)
            let fileURL = repoRoot.appendingPathComponent(entry.relativePath)
            let diskContent = try String(contentsOf: fileURL, encoding: .utf8)
            #expect(!diskContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        #expect(throws: PromptPrefixError.unknownPrefixID("non-existent")) {
            _ = try registry.resolve(id: "non-existent")
        }
        #expect(throws: PromptPrefixError.invalidPrefixID("bad prefix/id")) {
            _ = try registry.resolve(id: "bad prefix/id")
        }
        #expect(throws: PromptPrefixError.modeMismatch(
            id: PromptPrefixRegistry.captureFastJSONID,
            expected: .thinking,
            actual: .fastJSON
        )) {
            _ = try registry.resolve(id: PromptPrefixRegistry.captureFastJSONID, expectedMode: .thinking)
        }
    }

    @Test("InMemoryKeychainVault round-trips secrets safely without leaking plaintext")
    func keychainVaultRoundTrip() throws {
        let vault = InMemoryKeychainVault()
        #expect(try vault.loadSecret(for: "deepseek-api-key") == nil)

        try vault.saveSecret("sk-secret-alpha", for: "deepseek-api-key")
        #expect(try vault.loadSecret(for: "deepseek-api-key") == "sk-secret-alpha")
        #expect(!vault.description.contains("sk-secret-alpha"))

        try vault.saveSecret("sk-secret-beta", for: "deepseek-api-key")
        #expect(try vault.loadSecret(for: "deepseek-api-key") == "sk-secret-beta")

        try vault.deleteSecret(for: "deepseek-api-key")
        #expect(try vault.loadSecret(for: "deepseek-api-key") == nil)

        #expect(throws: KeychainVaultError.emptyAccount) {
            try vault.saveSecret("value", for: "   ")
        }
        #expect(throws: KeychainVaultError.emptySecret) {
            try vault.saveSecret("", for: "deepseek-api-key")
        }
    }

    @Test("DeepSeekASRClient enforces privacy circuit breaker and /v1/tools/asr payload contract")
    func asrClientContract() async throws {
        let vault = InMemoryKeychainVault(initialSecrets: ["deepseek-api-key": "sk-asr-test"])
        let transport = MockHTTPTransport { _ in
            let body = #"{"text":"明天提交 Focal M3 验证","model":"deepseek-asr","duration_seconds":1.8}"#
            return HTTPTransportResponse(statusCode: 200, body: Data(body.utf8))
        }
        let client = DeepSeekASRClient(keychainVault: vault, transport: transport)

        let privateASR = DeepSeekASRRequest(
            audioData: Data([0x01, 0x02, 0x03]),
            transcriptHint: "private note #private"
        )
        await #expect(throws: AIPrivacyError.circuitBreakerTripped(reason: "privacy token #private detected")) {
            _ = try await client.transcribe(privateASR)
        }
        #expect(await transport.callCount == 0)

        let normalASR = DeepSeekASRRequest(
            audioData: Data("FAKEWAV".utf8),
            mimeType: "audio/wav",
            fileName: "voice.wav",
            language: "zh",
            transcriptHint: "明天提交 Focal M3"
        )
        let result = try await client.transcribe(normalASR)
        #expect(result == DeepSeekASRResult(text: "明天提交 Focal M3 验证", model: "deepseek-asr", durationSeconds: 1.8))

        let requests = await transport.capturedRequests
        #expect(requests.count == 1)
        #expect(requests[0].url?.path == "/v1/tools/asr")
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer sk-asr-test")
        let payload = try JSONSerialization.jsonObject(with: try #require(requests[0].httpBody)) as? [String: Any]
        #expect(payload?["audio_base64"] as? String == Data("FAKEWAV".utf8).base64EncodedString())
        #expect(payload?["mime_type"] as? String == "audio/wav")
        #expect(payload?["system_prefix_id"] as? String == PromptPrefixRegistry.asrRefineID)
    }
}
