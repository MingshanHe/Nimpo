import Foundation

/// 模型接口：默认直接调 Claude 的 Messages API；也可以换成 OpenAI 兼容的接口（在不能用 Claude 的地区）。
/// 换一家只改设置，提示词、硬规则和学习逻辑都不动。
public struct AIConfig: Sendable, Equatable {
    public enum Provider: String, Sendable, CaseIterable { case anthropic, openai }
    public var provider: Provider
    public var baseURL: String        // 空 = 官方地址
    public var apiKey: String
    public var fastModel: String      // 错题讲解、随手记解析
    public var chatModel: String      // 情景陪练
    public var deepModel: String      // 每周分析

    public init(provider: Provider, baseURL: String, apiKey: String, fastModel: String, chatModel: String, deepModel: String) {
        self.provider = provider; self.baseURL = baseURL; self.apiKey = apiKey
        self.fastModel = fastModel; self.chatModel = chatModel; self.deepModel = deepModel
    }

    public init(settings: Settings, apiKey: String) {
        self.init(provider: Provider(rawValue: settings.aiProvider) ?? .anthropic, baseURL: settings.aiBaseURL, apiKey: apiKey,
                  fastModel: settings.aiModelFast, chatModel: settings.aiModelChat, deepModel: settings.aiModelDeep)
    }
}

public enum AITier: Sendable { case fast, chat, deep }

public enum AIError: Error, LocalizedError, Equatable {
    case noKey
    case http(Int, String)
    case network(String)
    case refused
    case truncated
    case badFormat

    public var errorDescription: String? {
        switch self {
        case .noKey: "还没有填 API 密钥（设置 → AI）"
        case .http(let c, let m): c == 401 ? "API 密钥不对（401）" : (c == 429 ? "请求太多或额度用完了（429），稍后再试" : "模型接口返回 \(c)：\(m)")
        case .network(let m): "连不上模型接口：\(m)"
        case .refused: "模型拒绝回答这条内容"
        case .truncated: "回答太长被截断了，请再试一次"
        case .badFormat: "模型返回的格式不对，请稍后再试"
        }
    }
}

public struct AIMessage: Sendable, Equatable {
    public var role: String   // user / assistant
    public var text: String
    public init(role: String, text: String) { self.role = role; self.text = text }
}

public final class AIClient: @unchecked Sendable {
    public let config: AIConfig
    let http: URLSession
    /// 最近一次请求的用量（输入、输出、缓存命中），设置页里显示。
    public private(set) var lastUsage: [String: Int] = [:]

    public init(config: AIConfig, http: URLSession = .shared) {
        self.config = config
        self.http = http
    }

    func model(_ tier: AITier) -> String {
        switch tier {
        case .fast: config.fastModel
        case .chat: config.chatModel
        case .deep: config.deepModel
        }
    }

    /// 要求按 JSON Schema 返回。格式不对重试一次，再失败报错。
    public func json(system: String, messages: [AIMessage], schema: [String: Any], tier: AITier,
                     effort: String = "low") async throws -> [String: Any] {
        guard !config.apiKey.isEmpty else { throw AIError.noKey }
        var lastError: Error = AIError.badFormat
        for _ in 0..<2 {
            do {
                let text = try await complete(system: system, messages: messages, schema: schema, tier: tier, effort: effort)
                if let obj = AIClient.parseJSONObject(text) { return obj }
                lastError = AIError.badFormat
            } catch let e as AIError where e == .badFormat || e == .truncated {
                lastError = e
            }
        }
        throw lastError
    }

    /// 从回答里取出 JSON 对象（兼容外面包了 ``` 的情况）。
    public static func parseJSONObject(_ text: String) -> [String: Any]? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            t = t.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if let r = t.range(of: "```", options: .backwards) { t = String(t[..<r.lowerBound]) }
        }
        if let s = t.firstIndex(of: "{"), let e = t.lastIndex(of: "}") { t = String(t[s...e]) }
        return (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any]
    }

    func complete(system: String, messages: [AIMessage], schema: [String: Any], tier: AITier, effort: String) async throws -> String {
        switch config.provider {
        case .anthropic: return try await anthropic(system: system, messages: messages, schema: schema, tier: tier, effort: effort)
        case .openai: return try await openAI(system: system, messages: messages, schema: schema, tier: tier)
        }
    }

    // MARK: Claude Messages API

    /// 拼出请求（单独拿出来，自检时不联网也能检查请求格式）。
    public func anthropicRequest(system: String, messages: [AIMessage], schema: [String: Any], tier: AITier,
                                 effort: String) throws -> URLRequest {
        let base = config.baseURL.isEmpty ? "https://api.anthropic.com" : config.baseURL
        guard let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/messages") else {
            throw AIError.network("接口地址不对")
        }
        let model = model(tier)
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            // 提示词放在 system 里并打缓存标记：陪练多轮对话时前缀不变，可以命中缓存
            "system": [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]],
            "messages": messages.map { ["role": $0.role, "content": $0.text] },
            "output_config": ["effort": effort, "format": ["type": "json_schema", "schema": schema]],
        ]
        // 每周分析要综合一周的数据，让模型自己决定要不要先想一想；讲解和陪练要快，不开
        if tier == .deep { body["thinking"] = ["type": "adaptive"] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = tier == .deep ? 300 : 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        // 安全分类器拒答时由服务器自动换一个模型重试（只在官方接口上有）
        if AIClient.supportsServerFallback(model: model), config.baseURL.isEmpty {
            body["fallbacks"] = "default"
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    func anthropic(system: String, messages: [AIMessage], schema: [String: Any], tier: AITier, effort: String) async throws -> String {
        let req = try anthropicRequest(system: system, messages: messages, schema: schema, tier: tier, effort: effort)
        let (data, h) = try await send(req)
        guard (200..<300).contains(h.statusCode) else { throw AIClient.httpError(h.statusCode, data) }
        return try AIClient.parseAnthropic(data, usage: &lastUsage)
    }

    public static func parseAnthropic(_ data: Data, usage: inout [String: Int]) throws -> String {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AIError.badFormat }
        if let u = o["usage"] as? [String: Any] { usage = u.compactMapValues { $0 as? Int } }
        switch o["stop_reason"] as? String {
        case "refusal": throw AIError.refused
        case "max_tokens": throw AIError.truncated
        default: break
        }
        let blocks = (o["content"] as? [[String: Any]]) ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIError.badFormat }
        return text
    }

    public static func supportsServerFallback(model: String) -> Bool {
        ["claude-opus-5-5", "claude-sonnet-5-5", "claude-opus-5", "claude-fable-5-1", "claude-fable-5-2"].contains(model)
    }

    // MARK: OpenAI 兼容接口

    func openAI(system: String, messages: [AIMessage], schema: [String: Any], tier: AITier) async throws -> String {
        let base = config.baseURL.isEmpty ? "https://api.openai.com/v1" : config.baseURL
        guard let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions") else {
            throw AIError.network("接口地址不对")
        }
        let schemaText = String(decoding: (try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
        let sys = system + "\n\n只输出一个 JSON 对象，符合这个 JSON Schema：\n" + schemaText
        let body: [String: Any] = [
            "model": model(tier),
            "messages": [["role": "system", "content": sys]] + messages.map { ["role": $0.role, "content": $0.text] },
            "response_format": ["type": "json_object"],
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = tier == .deep ? 300 : 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, h) = try await send(req)
        guard (200..<300).contains(h.statusCode) else { throw AIClient.httpError(h.statusCode, data) }
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let choice = (o["choices"] as? [[String: Any]])?.first,
              let msg = choice["message"] as? [String: Any], let text = msg["content"] as? String else { throw AIError.badFormat }
        if choice["finish_reason"] as? String == "length" { throw AIError.truncated }
        return text
    }

    func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, resp) = try await http.data(for: req)
            guard let h = resp as? HTTPURLResponse else { throw AIError.badFormat }
            return (data, h)
        } catch let e as AIError {
            throw e
        } catch {
            throw AIError.network(error.localizedDescription)
        }
    }

    static func httpError(_ code: Int, _ data: Data) -> AIError {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let msg = ((o?["error"] as? [String: Any])?["message"] as? String) ?? String(decoding: data.prefix(200), as: UTF8.self)
        return .http(code, msg)
    }
}
