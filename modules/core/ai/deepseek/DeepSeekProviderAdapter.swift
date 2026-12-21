import Foundation

/// Value-type HTTP response returned by `URLSessionHTTPTransportPort`.
public struct HTTPTransportResponse: Sendable, Equatable {
    public let statusCode: Int
    public let body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Injectable transport boundary enabling full offline unit testing.
public protocol URLSessionHTTPTransportPort: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPTransportResponse
}

/// Production `URLSession` adapter implementing `URLSessionHTTPTransportPort`.
public struct URLSessionHTTPTransport: URLSessionHTTPTransportPort, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw DeepSeekClientError.decodingFailed(reason: "non-HTTP response")
        }
        return HTTPTransportResponse(statusCode: httpResponse.statusCode, body: data)
    }
}

/// Configuration for DeepSeek dual-mode chat and ASR endpoints.
public struct DeepSeekConfiguration: Sendable, Equatable {
    public let baseURL: URL
    public let fastJSONModel: String
    public let thinkingModel: String
    public let asrRefineModel: String
    public let apiKeyAccount: String
    public let timeoutInterval: TimeInterval

    public init(
        baseURL: URL = URL(string: "https://api.deepseek.com")!,
        fastJSONModel: String = "deepseek-chat",
        thinkingModel: String = "deepseek-reasoner",
        asrRefineModel: String = "deepseek-chat",
        apiKeyAccount: String = "deepseek-api-key",
        timeoutInterval: TimeInterval = 30
    ) {
        self.baseURL = baseURL
        self.fastJSONModel = fastJSONModel
        self.thinkingModel = thinkingModel
        self.asrRefineModel = asrRefineModel
        self.apiKeyAccount = apiKeyAccount
        self.timeoutInterval = timeoutInterval
    }
}

/// Safe errors emitted by DeepSeek adapters without echoing credentials or private text.
public enum DeepSeekClientError: Error, Sendable, Equatable {
    case missingAPIKey
    case invalidEndpoint
    case emptyAudioPayload
    case httpError(statusCode: Int)
    case decodingFailed(reason: String)
}

/// DeepSeek adapter implementing dual-mode routing (non-thinking fast JSON vs thinking).
/// Always runs `PrivacyCircuitBreaker` before constructing any `URLRequest`.
public struct DeepSeekProviderAdapter: AIProviderPort, Sendable {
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

    public func model(for mode: AIMode) -> String {
        switch mode {
        case .fastJSON:
            return configuration.fastJSONModel
        case .thinking:
            return configuration.thinkingModel
        case .asrRefine:
            return configuration.asrRefineModel
        }
    }

    public func extract(_ request: AIExtractionRequest) async throws -> AIExtractionResult {
        try circuitBreaker.ensureAllowed(request)

        let prefix = try prefixRegistry.resolve(id: request.systemPrefixID)
        guard let apiKey = try keychainVault.loadSecret(for: configuration.apiKeyAccount),
              !apiKey.isEmpty
        else {
            throw DeepSeekClientError.missingAPIKey
        }

        let resolvedModel = model(for: request.mode)
        let urlRequest = try makeURLRequest(
            request: request,
            systemPrefix: prefix.content,
            model: resolvedModel,
            apiKey: apiKey
        )
        let response = try await transport.send(urlRequest)
        guard (200..<300).contains(response.statusCode) else {
            throw DeepSeekClientError.httpError(statusCode: response.statusCode)
        }

        let rawJSON = try decodeCompletionContent(from: response.body)
        return AIExtractionResult(rawJSON: rawJSON, model: resolvedModel, mode: request.mode)
    }

    private func makeURLRequest(
        request: AIExtractionRequest,
        systemPrefix: String,
        model: String,
        apiKey: String
    ) throws -> URLRequest {
        guard let endpoint = URL(string: "v1/chat/completions", relativeTo: configuration.baseURL)?.absoluteURL else {
            throw DeepSeekClientError.invalidEndpoint
        }
        let isThinking = request.mode == .thinking
        let payload = ChatCompletionPayload(
            model: model,
            messages: [
                .init(role: "system", content: systemPrefix),
                .init(role: "user", content: request.text),
            ],
            stream: false,
            temperature: isThinking ? nil : 0.1,
            responseFormat: isThinking ? nil : .init(type: "json_object"),
            thinking: .init(type: isThinking ? "enabled" : "disabled")
        )

        var urlRequest = URLRequest(url: endpoint, timeoutInterval: configuration.timeoutInterval)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = try JSONEncoder().encode(payload)
        return urlRequest
    }

    private func decodeCompletionContent(from data: Data) throws -> String {
        let decoded: ChatCompletionResponse
        do {
            decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        } catch {
            throw DeepSeekClientError.decodingFailed(reason: "invalid chat completion JSON")
        }
        guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
            throw DeepSeekClientError.decodingFailed(reason: "missing completion message content")
        }
        return content
    }
}

private struct ChatCompletionPayload: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    struct ResponseFormat: Encodable {
        let type: String
    }
    struct ThinkingConfig: Encodable {
        let type: String
    }

    let model: String
    let messages: [Message]
    let stream: Bool
    let temperature: Double?
    let responseFormat: ResponseFormat?
    let thinking: ThinkingConfig

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, thinking
        case responseFormat = "response_format"
    }
}

private struct ChatCompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }
    let choices: [Choice]
}
