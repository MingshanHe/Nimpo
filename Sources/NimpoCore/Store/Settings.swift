import Foundation

/// 随账号同步的设置。每项按 key 单独取最新的一份。
public struct Settings: Codable, Sendable, Equatable {
    public var dailyGoal = 4                 // 每天几个单元
    public var newSentencesPerDay = 6        // 每天新句子上限，硬规则限制在 3...12
    public var slowAudio = true              // 初期默认慢速
    public var showFurigana = true
    public var reminderEnabled = true
    public var macReminderEnabled = false    // Mac 默认不提醒
    public var reminderHours: [Int] = [8, 20]  // 自动跟着最常学习的两个时段走
    public var autoReminderHours = true
    public var keyboardFromStage = 2         // 阶段 2 起出键盘题
    public var aiEnabled = false
    public var aiExplain = true
    public var aiChat = true
    public var aiWeekly = true
    public var aiNotes = true
    public var aiProvider = "anthropic"      // anthropic / openai
    public var aiBaseURL = ""                // 空 = 官方地址
    public var aiModelFast = "claude-haiku-5-5"
    public var aiModelChat = "claude-sonnet-5-5"
    public var aiModelDeep = "claude-opus-5-5"
    public var speakingEnabled = true        // 不方便出声时关掉，开口题换成听选
    public var placementDone = false
    public var startUnitId: String? = nil

    public init() {}

    static let keys: [String] = [
        "dailyGoal", "newSentencesPerDay", "slowAudio", "showFurigana", "reminderEnabled", "macReminderEnabled",
        "reminderHours", "autoReminderHours", "keyboardFromStage", "aiEnabled", "aiExplain", "aiChat", "aiWeekly",
        "aiNotes", "aiProvider", "aiBaseURL", "aiModelFast", "aiModelChat", "aiModelDeep", "speakingEnabled",
        "placementDone", "startUnitId",
    ]

    /// 拆成一项一项的设置记录。
    public func records(changedFrom old: Settings?, at now: Date) -> [SettingRecord] {
        let new = Settings.dictionary(self)
        let prev = old.map(Settings.dictionary) ?? [:]
        return Settings.keys.compactMap { k in
            guard let v = new[k], prev[k] != v else { return nil }
            return SettingRecord(id: k, value: v, updatedAt: now)
        }
    }

    static func dictionary(_ s: Settings) -> [String: String] {
        guard let data = try? JSONEncoder().encode(s),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in obj {
            if let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys]) {
                out[k] = String(decoding: d, as: UTF8.self)
            }
        }
        return out
    }

    /// 从设置记录拼回来；缺的项用默认值。
    public static func from(_ records: [SettingRecord]) -> Settings {
        var obj: [String: Any] = [:]
        if let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any] { obj = base }
        for r in records {
            if let v = try? JSONSerialization.jsonObject(with: Data(r.value.utf8), options: [.fragmentsAllowed]) {
                obj[r.id] = v
            }
        }
        obj = obj.filter { !($0.value is NSNull) }
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let s = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return s
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        dailyGoal = v(.dailyGoal, d.dailyGoal)
        newSentencesPerDay = v(.newSentencesPerDay, d.newSentencesPerDay)
        slowAudio = v(.slowAudio, d.slowAudio)
        showFurigana = v(.showFurigana, d.showFurigana)
        reminderEnabled = v(.reminderEnabled, d.reminderEnabled)
        macReminderEnabled = v(.macReminderEnabled, d.macReminderEnabled)
        reminderHours = v(.reminderHours, d.reminderHours)
        autoReminderHours = v(.autoReminderHours, d.autoReminderHours)
        keyboardFromStage = v(.keyboardFromStage, d.keyboardFromStage)
        aiEnabled = v(.aiEnabled, d.aiEnabled)
        aiExplain = v(.aiExplain, d.aiExplain)
        aiChat = v(.aiChat, d.aiChat)
        aiWeekly = v(.aiWeekly, d.aiWeekly)
        aiNotes = v(.aiNotes, d.aiNotes)
        aiProvider = v(.aiProvider, d.aiProvider)
        aiBaseURL = v(.aiBaseURL, d.aiBaseURL)
        aiModelFast = v(.aiModelFast, d.aiModelFast)
        aiModelChat = v(.aiModelChat, d.aiModelChat)
        aiModelDeep = v(.aiModelDeep, d.aiModelDeep)
        speakingEnabled = v(.speakingEnabled, d.speakingEnabled)
        placementDone = v(.placementDone, d.placementDone)
        startUnitId = try? c.decodeIfPresent(String.self, forKey: .startUnitId)
    }
}
