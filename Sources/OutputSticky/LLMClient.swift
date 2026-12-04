import Foundation
import StickyCore

/// Zero-dependency HTTP client supporting OpenAI-compatible endpoints, native Anthropic Messages API, local Ollama.
struct LLMClient: Sendable {
    func extractTasks(
        context: LLMExtractionContext,
        settings: LLMSettings,
        apiKey: String
    ) async throws -> LLMExtractionResult {
        let trimmedInput = context.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedInput.isEmpty else {
            throw WorkbenchFailure.message("请先粘贴短信、邮件或通知正文")
        }
        let endpoint = try settings.validatedEndpoint()
        let model = try settings.validatedModel()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.provider.requiresAPIKey && key.isEmpty {
            throw WorkbenchFailure.message("请先在「API 配置」填写 \(settings.provider.displayName) 的 API Key")
        }

        let prompts = LLMTaskExtractor.buildPrompts(context: context)
        let responseData = try await sendCompletion(
            endpoint: endpoint,
            model: model,
            system: prompts.system,
            user: prompts.user,
            settings: settings,
            apiKey: key,
            requestJSONObject: !settings.provider.usesAnthropicWireFormat,
            maxTokens: 1600
        )
        let text = try LLMTaskExtractor.extractMessageText(
            from: responseData,
            anthropic: settings.provider.usesAnthropicWireFormat
        )
        return try LLMTaskExtractor.parseExtraction(from: text, context: context)
    }

    func testConnection(settings: LLMSettings, apiKey: String) async throws -> String {
        let endpoint = try settings.validatedEndpoint()
        let model = try settings.validatedModel()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.provider.requiresAPIKey && key.isEmpty {
            throw WorkbenchFailure.message("请填写 \(settings.provider.displayName) 的 API Key")
        }
        let responseData = try await sendCompletion(
            endpoint: endpoint,
            model: model,
            system: "Reply with OK.",
            user: "Ping",
            settings: settings,
            apiKey: key,
            requestJSONObject: false,
            maxTokens: 16
        )
        let reply = try LLMTaskExtractor.extractMessageText(
            from: responseData,
            anthropic: settings.provider.usesAnthropicWireFormat
        )
        return reply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sendCompletion(
        endpoint: URL,
        model: String,
        system: String,
        user: String,
        settings: LLMSettings,
        apiKey: String,
        requestJSONObject: Bool,
        maxTokens: Int
    ) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        let timeout = TimeInterval(max(5, min(120, settings.timeoutSeconds)))
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (data, statusCode) = try await performSingleRequest(
            session: session,
            endpoint: endpoint,
            model: model,
            system: system,
            user: user,
            settings: settings,
            apiKey: apiKey,
            includeJSONMode: requestJSONObject,
            maxTokens: maxTokens
        )

        // Some custom OpenAI-compatible gateways reject response_format; retry once without it.
        if statusCode == 400 && requestJSONObject && !settings.provider.usesAnthropicWireFormat {
            let (retryData, retryStatus) = try await performSingleRequest(
                session: session,
                endpoint: endpoint,
                model: model,
                system: system,
                user: user,
                settings: settings,
                apiKey: apiKey,
                includeJSONMode: false,
                maxTokens: maxTokens
            )
            try validateHTTP(status: retryStatus, data: retryData)
            return retryData
        }

        try validateHTTP(status: statusCode, data: data)
        return data
    }

    private func performSingleRequest(
        session: URLSession,
        endpoint: URL,
        model: String,
        system: String,
        user: String,
        settings: LLMSettings,
        apiKey: String,
        includeJSONMode: Bool,
        maxTokens: Int
    ) async throws -> (Data, Int) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let payload: [String: Any]
        if settings.provider.usesAnthropicWireFormat {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            payload = [
                "model": model,
                "max_tokens": maxTokens,
                "temperature": 0.2,
                "system": system,
                "messages": [
                    ["role": "user", "content": user]
                ]
            ]
        } else {
            if !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            var body: [String: Any] = [
                "model": model,
                "temperature": 0.2,
                "max_tokens": maxTokens,
                "messages": [
                    ["role": "system", "content": system],
                    ["role": "user", "content": user]
                ]
            ]
            if includeJSONMode {
                body["response_format"] = ["type": "json_object"]
            }
            payload = body
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WorkbenchFailure.message("模型接口返回了无效 HTTP 响应")
        }
        return (data, http.statusCode)
    }

    private func validateHTTP(status: Int, data: Data) throws {
        guard (200..<300).contains(status) else {
            let serverDetail = extractServerError(from: data)
            switch status {
            case 401, 403:
                throw WorkbenchFailure.message("API Key 鉴权失败（HTTP \(status)）\(serverDetail)")
            case 404:
                throw WorkbenchFailure.message("API 地址或模型名称不存在（HTTP 404）\(serverDetail)")
            case 429:
                throw WorkbenchFailure.message("模型接口触发限流或额度不足（HTTP 429）\(serverDetail)")
            default:
                throw WorkbenchFailure.message("模型接口返回 HTTP \(status)\(serverDetail)")
            }
        }
    }

    private func extractServerError(from data: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return "：\(msg.prefix(160))"
        }
        if let msg = obj["message"] as? String, !msg.isEmpty {
            return "：\(msg.prefix(160))"
        }
        return ""
    }
}
