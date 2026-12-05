import Foundation

public enum QuestionType: String, Codable, Sendable, CaseIterable {
    case intro          // 新句子：先听，再看文字（不计分）
    case kanaIntro      // 新假名：看字听音（不计分）
    case kanaReading    // 看假名选读音
    case listenKana     // 听音选假名
    case listenMeaning  // 听句子选意思
    case wordMeaning    // 看词选意思
    case listenWord     // 听词选意思
    case zhToJa         // 看中文选日语
    case order          // 词语排序组句
    case particle       // 助词填空
    case match          // 配对
    case dictation      // 听写：点选假名块
    case typeJa         // 看中文打出日语
    case speak          // 跟读开口说
    case dialogueFill   // 对话补全

    public var title: String {
        switch self {
        case .intro: "新句子"
        case .kanaIntro: "新假名"
        case .kanaReading: "选出读音"
        case .listenKana: "听音选假名"
        case .listenMeaning: "听句子，选意思"
        case .wordMeaning: "选出意思"
        case .listenWord: "听词，选意思"
        case .zhToJa: "用日语怎么说"
        case .order: "排成一句话"
        case .particle: "填上助词"
        case .match: "配对"
        case .dictation: "听写"
        case .typeJa: "打出日语"
        case .speak: "跟着说"
        case .dialogueFill: "接下一句"
        }
    }

    public var isScored: Bool { self != .intro && self != .kanaIntro }
    /// 题型对应的能力：听、说、读、写（记录页的四项等级）。
    public var skill: Skill {
        switch self {
        case .listenKana, .listenMeaning, .listenWord, .dictation: .listening
        case .speak: .speaking
        case .kanaReading, .wordMeaning, .intro, .kanaIntro, .match: .reading
        case .zhToJa, .order, .particle, .typeJa, .dialogueFill: .expression
        }
    }
}

public enum Skill: String, Codable, Sendable, CaseIterable {
    case listening, speaking, reading, expression
    public var title: String {
        switch self {
        case .listening: "听"
        case .speaking: "说"
        case .reading: "认读"
        case .expression: "表达"
        }
    }
}

public struct Choice: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var tokens: [Token]?   // 日语选项带注音
    public var sub: String?
    public init(id: String, text: String, tokens: [Token]? = nil, sub: String? = nil) {
        self.id = id; self.text = text; self.tokens = tokens; self.sub = sub
    }
}

public struct MatchPair: Codable, Sendable, Hashable, Identifiable {
    public var id: String         // 对应卡 id
    public var left: String       // 日语
    public var leftSub: String?   // 读音
    public var right: String      // 意思
}

public struct Question: Identifiable, Sendable {
    public var id: String = IDs.new()
    public var type: QuestionType
    public var cardIds: [String]
    public var prompt: String = ""
    public var promptTokens: [Token]? = nil
    public var audio: String? = nil
    public var hasSlowAudio = false
    public var choices: [Choice] = []
    public var answerId: String? = nil
    public var chips: [Choice] = []
    public var answerSequence: [String] = []
    public var pairs: [MatchPair] = []
    public var accepted: [String] = []
    public var speechTarget: String? = nil
    public var context: [DialogueLine] = []
    public var answerText: String = ""          // 答后显示的正确答案
    public var answerTokens: [Token]? = nil
    public var translation: String? = nil
    public var explanation: String = ""
    public var grammarId: String? = nil
    public var speakerRole: String? = nil

    public var cardId: String? { cardIds.first }
}

/// 用户的作答。
public enum Response: Sendable, Equatable {
    case choice(String)
    case sequence([String])
    case text(String)
    case speech(recognized: String, manualPass: Bool)
    case match(wrong: [String])  // 配错过的卡 id
    case seen                    // 介绍页看过了
    case skip                    // 换成别的题 / 不方便出声
}

public struct Feedback: Sendable, Equatable {
    public var correct: Bool
    public var expected: String
    public var explanation: String
    public var chosenText: String?
    public var similarity: Double?
    public var canRetry: Bool = false     // 开口题没通过，可以重说
}
