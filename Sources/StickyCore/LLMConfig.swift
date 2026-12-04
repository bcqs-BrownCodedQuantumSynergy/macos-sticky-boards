import Foundation

public enum LLMProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepseek
    case openai
    case gemini
    case anthropic
    case openrouter
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .anthropic: return "Anthropic Claude"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama (Local)"
        case .custom: return "Custom OpenAI-Compatible"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1/chat/completions"
        case .openai: return "https://api.openai.com/v1/chat/completions"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
        case .anthropic: return "https://api.anthropic.com/v1/messages"
        case .openrouter: return "https://openrouter.ai/api/v1/chat/completions"
        case .ollama: return "http://127.0.0.1:11434/v1/chat/completions"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .anthropic: return "claude-sonnet-4-5"
        case .openrouter: return "google/gemini-2.5-flash"
        case .ollama: return "qwen2.5:7b"
        case .custom: return ""
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollama
    }

    public var usesAnthropicWireFormat: Bool {
        self == .anthropic
    }
}

/// Non-secret LLM configuration stored in llm-config.json; API keys reside in macOS Keychain.
public struct LLMSettings: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var provider: LLMProviderPreset
    public var endpointURL: String
    public var model: String
    public var timeoutSeconds: Int

    public init(
        provider: LLMProviderPreset = .deepseek,
        endpointURL: String? = nil,
        model: String? = nil,
        timeoutSeconds: Int = 35
    ) {
        self.provider = provider
        self.endpointURL = endpointURL ?? provider.defaultEndpoint
        self.model = model ?? provider.defaultModel
        self.timeoutSeconds = max(5, min(120, timeoutSeconds))
    }

    public func validatedEndpoint() throws -> URL {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw WorkbenchFailure.message("API 地址格式无效，请填写完整 URL")
        }
        if scheme == "https" {
            return url
        }
        if scheme == "http" && (host == "127.0.0.1" || host == "localhost" || host == "::1") {
            return url
        }
        throw WorkbenchFailure.message("远程 API 仅允许 HTTPS 地址；HTTP 仅限本机 127.0.0.1 或 localhost")
    }

    public func validatedModel() throws -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 120 else {
            throw WorkbenchFailure.message("请填写有效的模型名称")
        }
        return trimmed
    }
}

public struct LLMSettingsStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func read() throws -> LLMSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return LLMSettings() }
        let decoded = try JSONDecoder().decode(LLMSettings.self, from: Data(contentsOf: url))
        guard decoded.version == 1 else {
            throw WorkbenchFailure.message("LLM 配置文件版本不支持，已保留原文件")
        }
        return decoded
    }

    public func save(_ settings: LLMSettings) throws {
        var normalized = settings
        normalized.version = 1
        normalized.timeoutSeconds = max(5, min(120, settings.timeoutSeconds))
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(normalized)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
