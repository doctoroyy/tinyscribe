import Foundation
import Security

public enum CloudLLMProviderPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case deepseek
    case dashscope
    case openai
    case custom

    public var id: String { rawValue }

    public var displayNameZH: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .dashscope: return "阿里云百炼（千问）"
        case .openai: return "OpenAI"
        case .custom: return "自定义兼容接口"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .dashscope: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .openai: return "https://api.openai.com/v1"
        case .custom: return ""
        }
    }

    public var defaultModelName: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .dashscope: return "qwen-turbo-latest"
        case .openai: return "gpt-4o-mini"
        case .custom: return ""
        }
    }
}

public struct CloudLLMConfiguration: Equatable, Sendable {
    public var isEnabled: Bool
    public var provider: CloudLLMProviderPreset
    public var baseURL: String
    public var modelName: String
    public var apiKey: String

    public init(
        isEnabled: Bool,
        provider: CloudLLMProviderPreset,
        baseURL: String,
        modelName: String,
        apiKey: String
    ) {
        self.isEnabled = isEnabled
        self.provider = provider
        self.baseURL = baseURL
        self.modelName = modelName
        self.apiKey = apiKey
    }

    public var isReady: Bool {
        isEnabled
            && !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Lightweight Keychain wrapper so user API keys are never stored in UserDefaults plaintext.
public enum APIKeyKeychainStore {
    private static let service = "com.doctoroyy.tinyscribe.cloud-llm"
    private static let account = "openai-compatible-api-key"

    @discardableResult
    public static func save(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return delete()
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    public static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8) else {
            return ""
        }
        return key
    }

    @discardableResult
    public static func delete() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Persistent settings store for optional BYOK cloud acceleration.
/// Default is OFF to preserve local-first privacy; API Key is stored exclusively in iOS Keychain.
public enum CloudLLMSettingsStore {
    public static let enabledKey = "tinyscribe.cloudLLM.enabled"
    public static let providerKey = "tinyscribe.cloudLLM.provider"
    public static let baseURLKey = "tinyscribe.cloudLLM.baseURL"
    public static let modelNameKey = "tinyscribe.cloudLLM.modelName"

    public static func load(defaults: UserDefaults = .standard) -> CloudLLMConfiguration {
        let isEnabled = defaults.bool(forKey: enabledKey)
        let providerRaw = defaults.string(forKey: providerKey) ?? CloudLLMProviderPreset.deepseek.rawValue
        let provider = CloudLLMProviderPreset(rawValue: providerRaw) ?? .deepseek
        let storedBaseURL = defaults.string(forKey: baseURLKey)
        let storedModel = defaults.string(forKey: modelNameKey)
        let baseURL = (storedBaseURL?.isEmpty == false) ? storedBaseURL! : provider.defaultBaseURL
        let modelName = (storedModel?.isEmpty == false) ? storedModel! : provider.defaultModelName
        let apiKey = APIKeyKeychainStore.load()
        return CloudLLMConfiguration(
            isEnabled: isEnabled,
            provider: provider,
            baseURL: baseURL,
            modelName: modelName,
            apiKey: apiKey
        )
    }

    public static func save(_ config: CloudLLMConfiguration, defaults: UserDefaults = .standard) {
        defaults.set(config.isEnabled, forKey: enabledKey)
        defaults.set(config.provider.rawValue, forKey: providerKey)
        defaults.set(config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: baseURLKey)
        defaults.set(config.modelName.trimmingCharacters(in: .whitespacesAndNewlines), forKey: modelNameKey)
        APIKeyKeychainStore.save(config.apiKey)
    }
}

public enum CloudLLMError: LocalizedError, Equatable, Sendable {
    case disabled
    case missingAPIKey
    case invalidBaseURL(String)
    case missingModelName
    case httpError(Int, String)
    case timeout
    case networkError(String)
    case emptyResponse
    case decodingError

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "未开启云端极速通道。"
        case .missingAPIKey:
            return "请先填写 API Key。"
        case .invalidBaseURL(let url):
            return "接口地址格式不正确：\(url)"
        case .missingModelName:
            return "请填写模型名称（如 deepseek-chat 或 qwen-turbo-latest）。"
        case .httpError(let code, let detail):
            if code == 401 || code == 403 {
                return "API Key 无效或无权限（HTTP \(code)）。"
            }
            if code == 429 {
                return "云端接口请求过于频繁或额度不足（HTTP 429）。"
            }
            return detail.isEmpty ? "云端接口返回错误（HTTP \(code)）。" : "云端接口错误（HTTP \(code)）：\(detail)"
        case .timeout:
            return "云端接口请求超时（20 秒），请检查网络或稍后重试。"
        case .networkError(let detail):
            return "网络连接失败：\(detail)"
        case .emptyResponse:
            return "云端接口未返回有效内容。"
        case .decodingError:
            return "无法解析云端接口返回的数据格式。"
        }
    }
}

/// Optional BYOK OpenAI-compatible cloud acceleration engine (POST /chat/completions).
public actor OpenAICompatibleLLMEngine {
    public static let defaultTimeout: TimeInterval = 20

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Normalizes a user-supplied base URL (strips trailing slashes and appends `/chat/completions` if absent).
    public nonisolated static func chatCompletionsURL(from rawBaseURL: String) throws -> URL {
        var cleaned = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else {
            throw CloudLLMError.invalidBaseURL(rawBaseURL)
        }
        let endpointString: String
        if cleaned.lowercased().hasSuffix("/chat/completions") {
            endpointString = cleaned
        } else {
            endpointString = cleaned + "/chat/completions"
        }
        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host,
              !host.isEmpty else {
            throw CloudLLMError.invalidBaseURL(rawBaseURL)
        }
        return url
    }

    /// Builds a standard OpenAI `POST /chat/completions` URLRequest.
    public nonisolated static func makeChatCompletionsRequest(
        baseURL: String,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double = 0.0,
        maxTokens: Int = 1200,
        timeout: TimeInterval = defaultTimeout
    ) throws -> URLRequest {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw CloudLLMError.missingAPIKey }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { throw CloudLLMError.missingModelName }

        let endpointURL = try chatCompletionsURL(from: baseURL)

        let payload = ChatCompletionsRequestBody(
            model: trimmedModel,
            messages: [
                .init(role: "system", content: systemPrompt),
                .init(role: "user", content: userPrompt),
            ],
            temperature: temperature,
            maxTokens: maxTokens,
            stream: false
        )

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    public func generate(
        systemPrompt: String,
        userPrompt: String,
        temperature: Double = 0.0,
        maxTokens: Int = 1200,
        config: CloudLLMConfiguration? = nil
    ) async throws -> String {
        let resolved = config ?? CloudLLMSettingsStore.load()
        guard resolved.isEnabled else { throw CloudLLMError.disabled }

        let request = try Self.makeChatCompletionsRequest(
            baseURL: resolved.baseURL,
            apiKey: resolved.apiKey,
            model: resolved.modelName,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            temperature: temperature,
            maxTokens: maxTokens,
            timeout: Self.defaultTimeout
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw CloudLLMError.timeout
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudLLMError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw CloudLLMError.decodingError
        }

        guard (200...299).contains(http.statusCode) else {
            let apiErr = (try? JSONDecoder().decode(APIErrorEnvelope.self, from: data))?.error?.message ?? ""
            throw CloudLLMError.httpError(http.statusCode, apiErr)
        }

        guard let decoded = try? JSONDecoder().decode(ChatCompletionsResponseBody.self, from: data) else {
            throw CloudLLMError.decodingError
        }

        guard let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw CloudLLMError.emptyResponse
        }
        return content
    }

    /// One-tap connectivity verification for Settings UI.
    public func testConnection(config: CloudLLMConfiguration) async throws -> (latencyMs: Int, reply: String) {
        var testConfig = config
        testConfig.isEnabled = true
        let start = CFAbsoluteTimeGetCurrent()
        let reply = try await generate(
            systemPrompt: "你是连接测试助手，只需回复“连接成功”四个字。",
            userPrompt: "测试连接",
            temperature: 0.0,
            maxTokens: 16,
            config: testConfig
        )
        let ms = max(1, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
        return (latencyMs: ms, reply: reply)
    }

    struct ChatCompletionsRequestBody: Encodable {
        let model: String
        let messages: [Message]
        let temperature: Double
        let maxTokens: Int
        let stream: Bool

        enum CodingKeys: String, CodingKey {
            case model
            case messages
            case temperature
            case maxTokens = "max_tokens"
            case stream
        }

        struct Message: Encodable {
            let role: String
            let content: String
        }
    }

    private struct ChatCompletionsResponseBody: Decodable {
        let choices: [Choice]

        struct Choice: Decodable {
            let message: Message
        }

        struct Message: Decodable {
            let content: String?
        }
    }

    private struct APIErrorEnvelope: Decodable {
        let error: APIErrorDetail?

        struct APIErrorDetail: Decodable {
            let message: String?
        }
    }
}
