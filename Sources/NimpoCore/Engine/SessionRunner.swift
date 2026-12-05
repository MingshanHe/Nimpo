import Foundation

/// 一次作答事件，交给 Learner 去更新卡片和写日志。
public struct AnswerEvent: Sendable {
    public var question: Question
    public var cardId: String
    public var correct: Bool
    public var ms: Int
    public var chosen: String?
    /// 是否计入排期：只有本节第一次作答、且不是开口题时才计入。
    public var scheduling: Bool
    public var sessionId: String
}

/// 一节练习的流程：出题、判对错、答错的题在末尾再出一次、记进度。
/// 和界面无关，界面只负责显示 current 和把作答交进来。
public final class SessionRunner: @unchecked Sendable {
    public let id = IDs.new()
    public let kind: SessionKind
    public let refId: String?
    public let startedAt: Date
    public private(set) var queue: [Question]
    public private(set) var position = 0
    public private(set) var scoredTotal = 0
    public private(set) var scoredCorrect = 0
    public private(set) var wrong: [Question] = []
    public private(set) var answeredCards: Set<String> = []
    private var requeued: Set<String> = []
    private var speakFailures: [String: Int] = [:]
    /// 开口题没法做（两次没过或不方便出声）时换成的题。
    public var fallback: ((Question) -> Question?)?
    public var onAnswer: ((AnswerEvent) -> Void)?
    /// 跳级测试、对话验收的及格线。
    public var passMark: Double?

    public init(kind: SessionKind, refId: String?, questions: [Question], startedAt: Date = Date()) {
        self.kind = kind; self.refId = refId; self.queue = questions; self.startedAt = startedAt
    }

    public var current: Question? { position < queue.count ? queue[position] : nil }
    public var isFinished: Bool { position >= queue.count }
    public var progress: Double { queue.isEmpty ? 1 : Double(position) / Double(queue.count) }
    public var accuracy: Double { scoredTotal == 0 ? 1 : Double(scoredCorrect) / Double(scoredTotal) }
    public var passed: Bool? { passMark.map { accuracy >= $0 } }

    /// 判对错，不改变状态。
    public static func evaluate(_ q: Question, _ r: Response) -> Feedback {
        let expected = q.answerText
        switch r {
        case .seen:
            return Feedback(correct: true, expected: expected, explanation: q.explanation)
        case .skip:
            return Feedback(correct: false, expected: expected, explanation: q.explanation)
        case .choice(let id):
            let chosen = q.choices.first { $0.id == id }?.text
            return Feedback(correct: id == q.answerId, expected: expected, explanation: q.explanation, chosenText: chosen)
        case .sequence(let seq):
            return Feedback(correct: seq == q.answerSequence, expected: expected, explanation: q.explanation,
                            chosenText: seq.joined())
        case .text(let t):
            let typed = KanaText.normalizeTyped(t)
            let best = q.accepted.map { KanaText.similarity(typed, $0) }.max() ?? 0
            let ok = q.accepted.contains(typed) || (typed.count >= 8 && best >= 0.92)
            return Feedback(correct: ok, expected: expected, explanation: q.explanation, chosenText: t, similarity: best)
        case .speech(let recognized, let manual):
            let target = KanaText.normalizeForSpeech(q.speechTarget ?? "")
            let heard = KanaText.normalizeForSpeech(KanaReading.hiragana(of: recognized, hints: q.answerTokens ?? []))
            let sim = KanaText.similarity(heard, target)
            return Feedback(correct: manual || sim >= 0.8, expected: expected, explanation: q.explanation,
                            chosenText: recognized, similarity: sim)
        case .match(let wrongIds):
            return Feedback(correct: wrongIds.isEmpty, expected: expected, explanation: q.explanation)
        }
    }

    /// 交一次作答。开口题没通过且还能重说时，不前进（Feedback.canRetry = true）。
    @discardableResult
    public func submit(_ r: Response, ms: Int) -> Feedback {
        guard let q = current else { return Feedback(correct: false, expected: "", explanation: "") }
        if !q.type.isScored {
            return Feedback(correct: true, expected: q.answerText, explanation: q.explanation)
        }
        if case .skip = r, q.type == .speak {
            replaceCurrentWithFallback()
            return Feedback(correct: true, expected: q.answerText, explanation: "换成了听力题。", canRetry: true)
        }
        var fb = SessionRunner.evaluate(q, r)
        if q.type == .speak && !fb.correct {
            let n = (speakFailures[q.id] ?? 0) + 1
            speakFailures[q.id] = n
            if n < 2 {
                fb.canRetry = true
                return fb
            }
            // 连续两次没通过：自动换成听选题，不卡住进度，也不计分
            replaceCurrentWithFallback()
            fb.canRetry = true
            fb.explanation = "两次没识别出来，换成听力题。识别结果不影响这句的熟练度。"
            return fb
        }
        record(q, fb, r, ms: ms)
        return fb
    }

    private func record(_ q: Question, _ fb: Feedback, _ r: Response, ms: Int) {
        let firstTime = !requeued.contains(q.id)
        if firstTime {
            scoredTotal += 1
            if fb.correct { scoredCorrect += 1 }
        }
        var wrongCards: Set<String> = []
        if case .match(let w) = r { wrongCards = Set(w) }
        for cardId in q.cardIds {
            let correct = q.type == .match ? !wrongCards.contains(cardId) : fb.correct
            let scheduling = !answeredCards.contains(cardId) && q.type != .speak && kind.schedules
            answeredCards.insert(cardId)
            onAnswer?(AnswerEvent(question: q, cardId: cardId, correct: correct, ms: ms,
                                  chosen: fb.chosenText, scheduling: scheduling, sessionId: id))
        }
        if !fb.correct && firstTime && kind.requeuesWrong {
            wrong.append(q)
            var again = q
            again.id = IDs.new()
            requeued.insert(again.id)
            queue.append(again)
        }
    }

    public func advance() {
        if position < queue.count { position += 1 }
    }

    public func replaceCurrentWithFallback() {
        guard let q = current else { return }
        if let f = fallback?(q) {
            queue[position] = f
        } else {
            advance()
        }
    }

    /// 结束时生成的学习单元记录。
    public func makeRecord(deviceId: String, now: Date = Date()) -> StudySession {
        StudySession(id: id, kind: kind, refId: refId, startedAt: startedAt, endedAt: now,
                     questions: scoredTotal, correct: scoredCorrect, passed: passed, completed: isFinished, deviceId: deviceId)
    }
}

extension SessionKind {
    /// 测试类的单元不把答错的题再出一遍。
    var requeuesWrong: Bool { ![.skipTest, .placement].contains(self) }
    /// 重温（点学过的节点）和测试不影响排期。
    var schedules: Bool { ![.relearn, .placement, .dialogue].contains(self) }
}
