import Foundation

/// Request contract for DeepSeek `/v1/tools/asr` transcription and refinement.
public struct DeepSeekASRRequest: Sendable, Equatable {
    public let audioData: Data
    public let mimeType: String
    public let fileName: String
    public let language: String?
    public let transcriptHint: String?
    public let tags: [String]
    public let isPrivate: Bool
    public let systemPrefixID: String

    public init(
        audioData: Data,
        mimeType: String = "audio/wav",
        fileName: String = "capture.wav",
        language: String? = "zh",
        transcriptHint: String? = nil,
        tags: [String] = [],
        isPrivate: Bool = false,
        systemPrefixID: String = PromptPrefixRegistry.asrRefineID
    ) {
        self.audioData = audioData
        self.mimeType = mimeType
        self.fileName = fileName
        self.language = language
        self.transcriptHint = transcriptHint
        self.tags = tags
        self.isPrivate = isPrivate
        self.systemPrefixID = systemPrefixID
    }
}

/// Structured response returned by `/v1/tools/asr`.
public struct DeepSeekASRResult: Sendable, Equatable, Codable {
    public let text: String
    public let model: String
    public let durationSeconds: Double?

    public init(text: String, model: String, durationSeconds: Double? = nil) {
        self.text = text
        self.model = model
        self.durationSeconds = durationSeconds
    }
}

/// DeepSeek `/v1/tools/asr` client guarded by `PrivacyCircuitBreaker` and injectable transport.
public struct DeepSeekASRClient: Sendable {
    public let configuration: DeepSeekConfiguration
    private let keychainVault: any KeychainVaultPort
    private let transport: any URLSessionHTTPTransportPort
    private let prefixRegistry: PromptPrefixRegistry
    private let circuitBreaker: PrivacyCircuitBreaker

    public init(
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        keychainVault: any KeychainVaultPort,
        transport: any URLSessionHTTPTransportPort = URLSessionHTTPTransport(),
        prefixRegistry: PromptPrefixRegistry = .defaultRegistry,
        circuitBreaker: PrivacyCircuitBreaker = PrivacyCircuitBreaker()
    ) {
        self.configuration = configuration
        self.keychainVault = keychainVault
        self.transport = transport
        self.prefixRegistry = prefixRegistry
        self.circuitBreaker = circuitBreaker
    }

    public func transcribe(_ request: DeepSeekASRRequest) async throws -> DeepSeekASRResult {
        try circuitBreaker.ensureAllowed(
            text: request.transcriptHint ?? "",
            tags: request.tags,
            isPrivate: request.isPrivate
        )
        guard !request.audioData.isEmpty else {
            throw DeepSeekClientError.emptyAudioPayload
        }

        let prefix = try prefixRegistry.resolve(id: request.systemPrefixID)
        guard let apiKey = try keychainVault.loadSecret(for: configuration.apiKeyAccount),
              !apiKey.isEmpty
        else {
            throw DeepSeekClientError.missingAPIKey
        }

        let urlRequest = try makeURLRequest(
            request: request,
            systemPrompt: prefix.content,
            apiKey: apiKey
        )
        let response = try await transport.send(urlRequest)
        guard (200..<300).contains(response.statusCode) else {
            throw DeepSeekClientError.httpError(statusCode: response.statusCode)
        }
        return try decodeResult(from: response.body)
    }

    private func makeURLRequest(
        request: DeepSeekASRRequest,
        systemPrompt: String,
        apiKey: String
    ) throws -> URLRequest {
        guard let endpoint = URL(string: "v1/tools/asr", relativeTo: configuration.baseURL)?.absoluteURL else {
            throw DeepSeekClientError.invalidEndpoint
        }
        let payload = ASRRequestPayload(
            audioBase64: request.audioData.base64EncodedString(),
            mimeType: request.mimeType,
            fileName: request.fileName,
            language: request.language,
            prompt: request.transcriptHint,
            systemPrefixID: request.systemPrefixID,
            systemPrompt: systemPrompt
        )

        var urlRequest = URLRequest(url: endpoint, timeoutInterval: configuration.timeoutInterval)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONEncoder().encode(payload)
        return urlRequest
    }

    private func decodeResult(from data: Data) throws -> DeepSeekASRResult {
        let decoded: ASRResponsePayload
        do {
            decoded = try JSONDecoder().decode(ASRResponsePayload.self, from: data)
        } catch {
            throw DeepSeekClientError.decodingFailed(reason: "invalid ASR response JSON")
        }
        guard !decoded.text.isEmpty else {
            throw DeepSeekClientError.decodingFailed(reason: "missing ASR transcript text")
        }
        return DeepSeekASRResult(
            text: decoded.text,
            model: decoded.model ?? "deepseek-asr",
            durationSeconds: decoded.durationSeconds
        )
    }
}

private struct ASRRequestPayload: Encodable {
    let audioBase64: String
    let mimeType: String
    let fileName: String
    let language: String?
    let prompt: String?
    let systemPrefixID: String
    let systemPrompt: String

    enum CodingKeys: String, CodingKey {
        case language, prompt
        case audioBase64 = "audio_base64"
        case mimeType = "mime_type"
        case fileName = "file_name"
        case systemPrefixID = "system_prefix_id"
        case systemPrompt = "system_prompt"
    }
}

private struct ASRResponsePayload: Decodable {
    let text: String
    let model: String?
    let durationSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case text, model
        case durationSeconds = "duration_seconds"
    }
}
