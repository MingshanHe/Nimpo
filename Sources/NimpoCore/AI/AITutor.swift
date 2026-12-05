import Foundation

/// AI 做的四件事：错题讲解、情景陪练（含纠错）、每周分析、随手记解析。
/// 排期和每天学多少仍由程序按规则算；AI 的建议先过硬规则，再由用户点“应用”。
public final class AITutor: @unchecked Sendable {
    public let client: AIClient
    public init(client: AIClient) { self.client = client }

    static func obj(_ props: [String: Any], required: [String]? = nil) -> [String: Any] {
        ["type": "object", "properties": props, "required": required ?? Array(props.keys).sorted(), "additionalProperties": false]
    }
    static let str: [String: Any] = ["type": "string"]
    static func arr(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }

    // MARK: 错题讲解

    public static let explainSchema = obj(["explanation": str])

    /// 答错后点“为什么”：用中文讲清楚为什么错、正确的为什么对。
    public func explain(question: Question, chosen: String?, learnerLevel: String) async throws -> String {
        let system = """
        你是日语老师，学生的母语是中文，水平：\(learnerLevel)。学生刚答错一道题。
        用中文解释为什么错、正确答案为什么对，最多 120 字。日语词后面用括号标假名读音，不用罗马音。
        如果是因为中文和日语里同一个汉字意思不同，要点出来。不要客套，不要重复题目。
        """
        var lines = ["题型：\(question.type.title)"]
        if !question.prompt.isEmpty { lines.append("题目：\(question.prompt)") }
        lines.append("正确答案：\(question.answerText)")
        if let t = question.translation { lines.append("意思：\(t)") }
        if let c = chosen { lines.append("学生选的：\(c)") }
        if !question.explanation.isEmpty { lines.append("课程里的说明：\(question.explanation)") }
        let o = try await client.json(system: system, messages: [AIMessage(role: "user", text: lines.joined(separator: "\n"))],
                                      schema: AITutor.explainSchema, tier: .fast, effort: "low")
        guard let e = o["explanation"] as? String, !e.isEmpty else { throw AIError.badFormat }
        return e
    }

    // MARK: 情景陪练

    public struct ChatTurn: Sendable, Equatable {
        public var ja: String
        public var kana: String
        public var zh: String
        public var hint: String?
        public var finished: Bool
    }

    public static let chatSchema = obj([
        "ja": str, "kana": str, "zh": str,
        "hint_zh": str,
        "finished": ["type": "boolean"],
    ])

    public static func chatSystem(scene: String, role: String, words: [String], level: String) -> String {
        """
        你在和一个学日语的中国人做情景对话练习。场景：\(scene)。你扮演：\(role)。学生水平：\(level)。
        规则：
        - 每次只说一两句短句，用です/ます体，尽量只用下面这些学过的词和最基础的语法：\(words.prefix(150).joined(separator: "、"))
        - 学生说错了也先自然地接下去，不要在对话里纠错（纠错在结束后单独做）。
        - 学生用中文或说不出来时，用更简单的说法重说一遍。
        - 大约 8 轮后或场景自然结束时，说一句结束语，并把 finished 设为 true。
        输出字段：ja 是你说的日语（可带汉字）；kana 是全假名读音；zh 是中文意思；hint_zh 用中文提示学生下一句可以怎么回答（不给出日语原句）；finished 表示对话是否结束。
        """
    }

    public func chatReply(scene: String, role: String, words: [String], level: String, history: [ChatMessage]) async throws -> ChatTurn {
        var msgs = history.map { AIMessage(role: $0.role == "assistant" ? "assistant" : "user", text: $0.text) }
        if msgs.isEmpty || msgs.first?.role == "assistant" {
            msgs.insert(AIMessage(role: "user", text: "（开始对话。请你先开口。）"), at: 0)
        }
        let o = try await client.json(system: AITutor.chatSystem(scene: scene, role: role, words: words, level: level),
                                      messages: msgs, schema: AITutor.chatSchema, tier: .chat, effort: "low")
        guard let ja = o["ja"] as? String, !ja.isEmpty else { throw AIError.badFormat }
        return ChatTurn(ja: ja, kana: (o["kana"] as? String) ?? ja, zh: (o["zh"] as? String) ?? "",
                        hint: (o["hint_zh"] as? String).flatMap { $0.isEmpty ? nil : $0 }, finished: (o["finished"] as? Bool) ?? false)
    }

    public static let reportSchema = obj([
        "summary": str,
        "corrections": arr(obj(["original": str, "better": str, "why": str])),
    ])

    /// 对话结束后的纠错报告。纠错只是建议，要不要做成卡片由用户决定。
    public func chatReport(scene: String, history: [ChatMessage]) async throws -> (summary: String, corrections: [Correction]) {
        let transcript = history.map { "\($0.role == "assistant" ? "对方" : "学生")：\($0.text)" }.joined(separator: "\n")
        let system = """
        你是日语老师。下面是学生在「\(scene)」场景里的对话练习记录。
        找出学生说的日语里不自然或错误的地方（最多 6 处），每处给出原句、更好的说法（日语）和中文原因（一句话）。
        学生说对的不要列。summary 用中文写一两句总评，先说做得好的一点。
        """
        let o = try await client.json(system: system, messages: [AIMessage(role: "user", text: transcript)],
                                      schema: AITutor.reportSchema, tier: .chat, effort: "medium")
        let cs = (o["corrections"] as? [[String: Any]] ?? []).compactMap { c -> Correction? in
            guard let a = c["original"] as? String, let b = c["better"] as? String else { return nil }
            return Correction(original: a, better: b, why: (c["why"] as? String) ?? "")
        }
        return ((o["summary"] as? String) ?? "", cs)
    }

    // MARK: 每周分析

    public static let weeklySchema = obj([
        "summary": str,
        "weaknesses": arr(str),
        "suggestions": arr(str),
        "new_sentences_per_day": ["type": "integer"],
        "skip_test_units": arr(str),
    ])

    public struct WeeklyResult: Sendable {
        public var summary: String
        public var weaknesses: [String]
        public var suggestions: [String]
        public var proposedNewPerDay: Int
        public var allowedNewPerDay: Int     // 过了硬规则之后
        public var skipTestUnits: [String]
    }

    /// 每周分析：只发汇总数据，不发原始记录。
    public func weekly(digest: [String: Any], currentNewPerDay: Int, reviewAccuracy: Double, onTime: Bool,
                       unitTitles: [String: String]) async throws -> WeeklyResult {
        let data = try JSONSerialization.data(withJSONObject: digest, options: [.sortedKeys, .prettyPrinted])
        let system = """
        你是日语学习教练。学生是中文母语者，每天用零碎时间学生存日语。下面是他过去 7 天的学习汇总（JSON）。
        请找出最需要解决的 1 到 3 个问题，给出具体可执行的建议（中文，每条一句）。
        new_sentences_per_day 是你建议下周每天学几个新句子（整数，3 到 12）。
        skip_test_units 列出你认为学生可能已经会了、值得做跳级测试的单元 id（可以为空）。可选单元：\(unitTitles.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "，"))
        summary 用中文两三句话总结这一周，先说进步。
        """
        let o = try await client.json(system: system, messages: [AIMessage(role: "user", text: String(decoding: data, as: UTF8.self))],
                                      schema: AITutor.weeklySchema, tier: .deep, effort: "medium")
        let proposed = (o["new_sentences_per_day"] as? Int) ?? currentNewPerDay
        // 硬规则：先按复习正确率限幅，再限制在 3 到 12
        let ruleBased = HardRules.adjustNewPerDay(current: currentNewPerDay, reviewAccuracy: reviewAccuracy, onTime: onTime)
        let allowed = HardRules.limitAISuggestion(proposed: proposed, current: currentNewPerDay, ruleBased: ruleBased)
        return WeeklyResult(summary: (o["summary"] as? String) ?? "",
                            weaknesses: (o["weaknesses"] as? [String]) ?? [],
                            suggestions: (o["suggestions"] as? [String]) ?? [],
                            proposedNewPerDay: proposed, allowedNewPerDay: allowed,
                            skipTestUnits: ((o["skip_test_units"] as? [String]) ?? []).filter { unitTitles[$0] != nil })
    }

    // MARK: 随手记解析

    public static let noteSchema = obj([
        "ja": str, "kana": str, "zh": str, "explain": str,
        "tokens": arr(obj(["surface": str, "reading": str])),
    ])

    /// 把一句日语解析成句子卡：读音、意思、分词注音和一句讲解。
    public func parseNote(_ text: String) async throws -> NoteRecord {
        let system = """
        学生贴来一句在生活里看到或听到的日语。请：
        - ja：原句（去掉多余空白，保持原文，不要改写）；
        - kana：整句的平假名读音（外来语也写平假名或片假名都可以）；
        - zh：自然的中文意思；
        - tokens：按词切分，surface 是原文片段，reading 是该片段的假名读音；所有 surface 依次拼起来必须正好等于 ja，标点单独成一个 token；
        - explain：用中文说明句子里最值得学的一点（语法或用法），最多 60 字。
        """
        let o = try await client.json(system: system, messages: [AIMessage(role: "user", text: text)],
                                      schema: AITutor.noteSchema, tier: .fast, effort: "low")
        guard let ja = o["ja"] as? String, let kana = o["kana"] as? String, let zh = o["zh"] as? String else { throw AIError.badFormat }
        var tokens = (o["tokens"] as? [[String: Any]] ?? []).compactMap { t -> Token? in
            guard let s = t["surface"] as? String, let r = t["reading"] as? String else { return nil }
            return Token(surface: s, reading: r)
        }
        // 分词拼不回原句时不用分词，整句一个注音
        if tokens.map(\.surface).joined() != ja { tokens = [Token(surface: ja, reading: kana)] }
        let now = Date()
        return NoteRecord(createdAt: now, updatedAt: now, text: ja, kana: kana, zh: zh, tokens: tokens, explain: o["explain"] as? String)
    }
}

extension HardRules {
    /// AI 建议的新句子数：不能超过按复习正确率算出的数（正确率低时规则要减，AI 不能反过来加），
    /// 可以比它更保守；最终限制在 3 到 12。
    public static func limitAISuggestion(proposed: Int, current: Int, ruleBased: Int) -> Int {
        min(clampNewPerDay(proposed), ruleBased)
    }
}
