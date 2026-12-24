import Foundation

public struct ChatMessage: Codable, Sendable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

/// Unified native SSE streaming client compatible with OpenAI (`api.openai.com`),
/// DeepSeek (`api.deepseek.com`), and any third-party OpenAI-compatible proxy.
public struct OpenAICompatibleSSEClient: Sendable {
    public let baseURL: String
    public let apiKey: String
    public let model: String
    public let timeoutSeconds: TimeInterval

    public init(baseURL: String, apiKey: String, model: String, timeoutSeconds: TimeInterval = 40) {
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeoutSeconds = timeoutSeconds
    }

    /// Normalizes user-entered URLs (`https://api.deepseek.com`, `https://api.deepseek.com/v1/`,
    /// `https://api.deepseek.com/v1/chat/completions`, etc.) into a clean `/v1` base URL without trailing slash.
    public static func normalizeBaseV1URL(_ raw: String) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while url.hasSuffix("/") {
            url.removeLast()
        }
        if url.hasSuffix("/chat/completions") {
            url = String(url.dropLast("/chat/completions".count))
        }
        if !url.hasPrefix("http://") && !url.hasPrefix("https://") {
            url = "https://\(url)"
        }
        // If path has no version segment at all (e.g. `https://api.deepseek.com` or `https://api.openai.com`), append `/v1`
        if let components = URLComponents(string: url) {
            let path = components.path
            if path.isEmpty || path == "/" {
                return "\(url)/v1"
            }
        }
        return url
    }

    public static func buildChatCompletionsURL(from rawBaseURL: String) -> URL? {
        let base = normalizeBaseV1URL(rawBaseURL)
        return URL(string: "\(base)/chat/completions")
    }

    /// Parses a single SSE line (`data: {...}`) and extracts token delta, reasoning tick, or completion marker.
    public enum SSELineParseResult: Equatable, Sendable {
        case ignore
        case reasoningTick
        case delta(String)
        case done
    }

    public static func parseSSELine(_ line: String) -> SSELineParseResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else {
            return .ignore
        }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            return .done
        }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return .ignore
        }

        if let delta = first["delta"] as? [String: Any] {
            if let content = delta["content"] as? String, !content.isEmpty {
                return .delta(content)
            }
            if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                return .reasoningTick
            }
        }
        return .ignore
    }

    /// Strips `<think>...</think>` reasoning blocks (including unclosed trailing `<think>...` during live streaming)
    /// emitted by DeepSeek-R1 / Qwen / local reasoning models so thought traces never leak into user input fields.
    public static func stripThinkBlocks(_ raw: String) -> (visibleText: String, isInsideThinkBlock: Bool) {
        var result = raw
        var insideUnclosedThink = false

        while let startRange = result.range(of: "<think>") {
            if let endRange = result.range(of: "</think>", range: startRange.upperBound..<result.endIndex) {
                result.removeSubrange(startRange.lowerBound..<endRange.upperBound)
            } else {
                // Still streaming inside `<think>...`
                result.removeSubrange(startRange.lowerBound..<result.endIndex)
                insideUnclosedThink = true
                break
            }
        }

        let cleaned = result.replacingOccurrences(of: "</think>", with: "")
        return (cleaned.trimmingCharacters(in: .whitespacesAndNewlines), insideUnclosedThink)
    }

    /// Streams chat completion deltas token-by-token.
    public func streamChat(
        messages: [ChatMessage],
        temperature: Double = 0.25,
        maxTokens: Int? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !apiKey.isEmpty else {
                        throw LLMClientError.missingAPIKey
                    }
                    guard !model.isEmpty else {
                        throw LLMClientError.missingModel
                    }
                    guard let endpoint = Self.buildChatCompletionsURL(from: baseURL) else {
                        throw LLMClientError.invalidURL(baseURL)
                    }

                    var request = URLRequest(url: endpoint)
                    request.httpMethod = "POST"
                    request.timeoutInterval = timeoutSeconds
                    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")

                    var payload: [String: Any] = [
                        "model": model,
                        "messages": messages.map { ["role": $0.role, "content": $0.content] },
                        "temperature": temperature,
                        "stream": true
                    ]
                    if let maxTokens {
                        payload["max_tokens"] = maxTokens
                    }

                    request.httpBody = try JSONSerialization.data(withJSONObject: payload)

                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw LLMClientError.networkError("服务器未返回有效的 HTTP 响应。")
                    }

                    if !(200...299).contains(http.statusCode) {
                        var errorLines: [String] = []
                        for try await line in bytes.lines {
                            errorLines.append(line)
                            if errorLines.count > 25 { break }
                        }
                        let rawBody = errorLines.joined(separator: "\n")
                        throw LLMClientError.httpError(http.statusCode, Self.extractErrorMessage(from: rawBody))
                    }

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        switch Self.parseSSELine(line) {
                        case .ignore, .reasoningTick:
                            continue
                        case .delta(let text):
                            continuation.yield(text)
                        case .done:
                            continuation.finish()
                            return
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Collects full response string from streaming chat.
    public func completeChat(messages: [ChatMessage], temperature: Double = 0.1, maxTokens: Int? = nil) async throws -> String {
        var result = ""
        for try await chunk in streamChat(messages: messages, temperature: temperature, maxTokens: maxTokens) {
            result += chunk
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Quick connectivity & key check returning round-trip latency in milliseconds.
    public func testConnection() async throws -> Int {
        let start = ContinuousClock.now
        _ = try await completeChat(
            messages: [ChatMessage(role: "user", content: "Reply with OK only.")],
            temperature: 0,
            maxTokens: 6
        )
        let elapsed = ContinuousClock.now - start
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        return max(1, ms)
    }

    private static func extractErrorMessage(from raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "未知接口错误" : String(cleaned.prefix(200))
    }
}

public enum LLMClientError: LocalizedError {
    case missingAPIKey
    case missingModel
    case invalidURL(String)
    case networkError(String)
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "尚未配置大模型 API Key，请点击右上角齿轮在设置中粘贴 DeepSeek 或 OpenAI API Key。"
        case .missingModel:
            return "模型名称不能为空。"
        case .invalidURL(let url):
            return "无效的 API 地址：\(url)"
        case .networkError(let msg):
            return "网络请求失败：\(msg)"
        case .httpError(let code, let msg):
            return "API 错误 (HTTP \(code))：\(msg)"
        }
    }
}
