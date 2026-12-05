import Foundation

// MARK: - 学习记录（存本机，登录后同步）

/// 同步时用的记录种类。append：只追加；latest：按版本取最新。
public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case card, log, session, placement, report, chat, note, setting

    public var mergeRule: MergeRule {
        switch self {
        case .log, .session, .placement: .append
        case .card, .report, .chat, .note, .setting: .latest
        }
    }
}

public enum MergeRule: Sendable { case append, latest }

public protocol Record: Codable, Sendable, Identifiable where ID == String {
    static var kind: RecordKind { get }
    /// latest 规则比较用的版本：毫秒时间戳。
    var version: Double { get }
}

/// 一张卡的记忆状态。
public struct CardState: Record, Hashable {
    public static let kind = RecordKind.card
    public enum Status: String, Codable, Sendable {
        case active      // 正常排期
        case known       // 点了“已经会了”，到 verifyAt 再验证一次
        case graduated   // 已毕业，到 due 时抽查
        case flagged     // 标记“这句有问题”，暂停
    }

    public var id: String              // 内容 id
    public var kind: ItemKind
    public var stability: Double       // 天
    public var difficulty: Double      // 1...10
    public var due: Date
    public var lastReview: Date?
    public var reps: Int
    public var lapses: Int
    public var status: Status
    public var avgMs: Double?          // 最近作答平均用时（假名过关用）
    public var recentCorrect: [Bool]   // 最近 8 次对错
    public var introducedAt: Date?     // 第一次作答的时间（算每天新学多少）
    public var updatedAt: Date

    public var version: Double { updatedAt.timeIntervalSince1970 * 1000 }
    public var isNew: Bool { reps == 0 }

    public init(id: String, kind: ItemKind, now: Date) {
        self.id = id; self.kind = kind
        stability = 0; difficulty = 0; due = now; lastReview = nil
        reps = 0; lapses = 0; status = .active; avgMs = nil; recentCorrect = []
        updatedAt = now
    }

    public var recentAccuracy: Double? {
        recentCorrect.isEmpty ? nil : Double(recentCorrect.filter { $0 }.count) / Double(recentCorrect.count)
    }
}

/// 一次作答。
public struct ReviewLog: Record, Hashable {
    public static let kind = RecordKind.log
    public var id: String
    public var cardId: String
    public var at: Date
    public var correct: Bool
    public var grade: Int              // 1 再来 2 困难 3 良好 4 容易；0 表示不计入排期
    public var ms: Int
    public var questionType: String
    public var chosen: String?
    public var expected: String?
    public var sessionId: String?
    public var deviceId: String
    public var version: Double { at.timeIntervalSince1970 * 1000 }
    public init(id: String = IDs.new(), cardId: String, at: Date, correct: Bool, grade: Int, ms: Int, questionType: String,
                chosen: String? = nil, expected: String? = nil, sessionId: String? = nil, deviceId: String) {
        self.id = id; self.cardId = cardId; self.at = at; self.correct = correct; self.grade = grade; self.ms = ms
        self.questionType = questionType; self.chosen = chosen; self.expected = expected; self.sessionId = sessionId; self.deviceId = deviceId
    }
}

public enum SessionKind: String, Codable, Sendable, CaseIterable {
    case lesson, review, flash, kana, skipTest, placement, dialogue, listening, chat, relearn
    public var title: String {
        switch self {
        case .lesson: "微课"
        case .review: "复习"
        case .flash: "闪练"
        case .kana: "假名练习"
        case .skipTest: "跳级测试"
        case .placement: "定位测试"
        case .dialogue: "对话验收"
        case .listening: "听力"
        case .chat: "陪练"
        case .relearn: "重温"
        }
    }
}

/// 一个学习单元（一次微课、一次复习……）。
public struct StudySession: Record, Hashable {
    public static let kind = RecordKind.session
    public var id: String
    public var kind: SessionKind
    public var refId: String?          // 课 id、单元 id、对话 id
    public var startedAt: Date
    public var endedAt: Date
    public var questions: Int
    public var correct: Int
    public var passed: Bool?           // 跳级测试、对话验收是否通过
    public var completed: Bool         // 是否做完（中途退出为 false）
    public var deviceId: String
    public var version: Double { endedAt.timeIntervalSince1970 * 1000 }
    public var seconds: Double { endedAt.timeIntervalSince(startedAt) }
    public init(id: String = IDs.new(), kind: SessionKind, refId: String? = nil, startedAt: Date, endedAt: Date, questions: Int,
                correct: Int, passed: Bool? = nil, completed: Bool, deviceId: String) {
        self.id = id; self.kind = kind; self.refId = refId; self.startedAt = startedAt; self.endedAt = endedAt
        self.questions = questions; self.correct = correct; self.passed = passed; self.completed = completed; self.deviceId = deviceId
    }
}

public struct PlacementResult: Record, Hashable {
    public static let kind = RecordKind.placement
    public var id: String
    public var at: Date
    public var level: Int              // 0...3
    public var scores: [String: Double]
    public var startUnitId: String
    public var deviceId: String
    public var version: Double { at.timeIntervalSince1970 * 1000 }
}

/// AI 每周分析和已生效的调整。
public struct WeeklyReport: Record, Hashable {
    public static let kind = RecordKind.report
    public var id: String
    public var createdAt: Date
    public var updatedAt: Date
    public var summary: String
    public var weaknesses: [String]
    public var suggestions: [String]
    public var proposedNewPerDay: Int?
    public var appliedNewPerDay: Int?
    public var applied: Bool
    public var version: Double { updatedAt.timeIntervalSince1970 * 1000 }
    public init(id: String = IDs.new(), createdAt: Date, updatedAt: Date, summary: String, weaknesses: [String], suggestions: [String],
                proposedNewPerDay: Int?, appliedNewPerDay: Int?, applied: Bool) {
        self.id = id; self.createdAt = createdAt; self.updatedAt = updatedAt; self.summary = summary; self.weaknesses = weaknesses
        self.suggestions = suggestions; self.proposedNewPerDay = proposedNewPerDay; self.appliedNewPerDay = appliedNewPerDay; self.applied = applied
    }
}

public struct ChatMessage: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var role: String            // user / assistant
    public var text: String
    public var kana: String?
    public var zh: String?
    public init(id: String = UUID().uuidString, role: String, text: String, kana: String? = nil, zh: String? = nil) {
        self.id = id; self.role = role; self.text = text; self.kana = kana; self.zh = zh
    }
}

public struct Correction: Codable, Sendable, Hashable {
    public var original: String
    public var better: String
    public var why: String
    public init(original: String, better: String, why: String) { self.original = original; self.better = better; self.why = why }
}

public struct ChatRecord: Record, Hashable {
    public static let kind = RecordKind.chat
    public var id: String
    public var unitId: String?
    public var scene: String
    public var startedAt: Date
    public var updatedAt: Date
    public var messages: [ChatMessage]
    public var corrections: [Correction]
    public var version: Double { updatedAt.timeIntervalSince1970 * 1000 }
    public init(id: String = IDs.new(), unitId: String?, scene: String, startedAt: Date, updatedAt: Date,
                messages: [ChatMessage] = [], corrections: [Correction] = []) {
        self.id = id; self.unitId = unitId; self.scene = scene; self.startedAt = startedAt; self.updatedAt = updatedAt
        self.messages = messages; self.corrections = corrections
    }
}

/// 随手记：原文和解析结果；解析后作为一张句子卡进入复习。
public struct NoteRecord: Record, Hashable {
    public static let kind = RecordKind.note
    public var id: String
    public var createdAt: Date
    public var updatedAt: Date
    public var text: String
    public var kana: String?
    public var zh: String?
    public var tokens: [Token]?
    public var explain: String?
    public var deleted: Bool
    public var version: Double { updatedAt.timeIntervalSince1970 * 1000 }
    public var isParsed: Bool { kana != nil && zh != nil }

    /// 解析好的随手记当成一个句子；卡 id 是 note- 加记录 id。
    public var sentence: Sentence? {
        guard let kana, let zh else { return nil }
        let toks = (tokens?.isEmpty == false) ? tokens! : [Token(surface: text, reading: kana)]
        return Sentence(id: "note-\(id)", speaker: "me", ja: text, kana: kana, zh: zh, tokens: toks, note: explain)
    }
    public init(id: String = IDs.new(), createdAt: Date, updatedAt: Date, text: String, kana: String? = nil, zh: String? = nil,
                tokens: [Token]? = nil, explain: String? = nil, deleted: Bool = false) {
        self.id = id; self.createdAt = createdAt; self.updatedAt = updatedAt; self.text = text; self.kana = kana; self.zh = zh
        self.tokens = tokens; self.explain = explain; self.deleted = deleted
    }
}

/// 一项设置。按 key 取最新。
public struct SettingRecord: Record, Hashable {
    public static let kind = RecordKind.setting
    public var id: String              // key
    public var value: String           // JSON 文本
    public var updatedAt: Date
    public var version: Double { updatedAt.timeIntervalSince1970 * 1000 }
}

public enum IDs {
    public static func new() -> String { UUID().uuidString.lowercased() }
}
