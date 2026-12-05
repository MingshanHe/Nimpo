import Foundation

/// 定位测试：五个模块、四档定级，决定从哪个单元开始，并记下每个假名的熟练度。
public final class PlacementTest: @unchecked Sendable {
    public enum Module: String, CaseIterable, Sendable {
        case kana, listening, vocabulary, sentences, grammar
        public var title: String {
            switch self {
            case .kana: "假名认读"
            case .listening: "听辨"
            case .vocabulary: "词汇"
            case .sentences: "句子听力"
            case .grammar: "助词"
            }
        }
    }

    public let runner: SessionRunner
    public private(set) var moduleOf: [String: Module] = [:]
    public private(set) var answers: [(Module, Bool, String?)] = []
    let learner: Learner

    public init(learner: Learner) {
        self.learner = learner
        let index = learner.index
        var b = QuestionBuilder(index: index)
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        var qs: [(Module, Question)] = []
        let hira = index.course.kana.filter { $0.isHiragana && $0.group == "basic" }.shuffled(using: &rng)
        let kata = index.course.kana.filter { !$0.isHiragana && $0.group == "basic" }.shuffled(using: &rng)
        for k in hira.prefix(6) + kata.prefix(2) { qs.append((.kana, b.kanaReading(k))) }
        let voiced = index.course.kana.filter { $0.isHiragana && $0.group != "basic" }.shuffled(using: &rng)
        for k in voiced.prefix(5) { qs.append((.listening, b.listenKana(k))) }
        let s0 = index.units.filter { $0.stage == 0 }, s1 = index.units.filter { $0.stage == 1 }
        for w in s0.flatMap(\.words).shuffled(using: &rng).prefix(3) + s1.flatMap(\.words).shuffled(using: &rng).prefix(3) {
            qs.append((.vocabulary, b.wordMeaning(w)))
        }
        let sen0 = s0.flatMap { $0.lessons.flatMap(\.sentences) }.shuffled(using: &rng)
        let sen1 = s1.flatMap { $0.lessons.flatMap(\.sentences) }.shuffled(using: &rng)
        for s in sen0.prefix(2) + sen1.prefix(3) { qs.append((.sentences, b.listenMeaning(s))) }
        for s in sen1.filter({ b.canParticle($0) }).prefix(4) { qs.append((.grammar, b.particle(s))) }
        runner = SessionRunner(kind: .placement, refId: nil, questions: qs.map(\.1), startedAt: learner.now())
        for (m, q) in qs { moduleOf[q.id] = m }
        runner.onAnswer = { [weak self] e in
            guard let self, let m = self.moduleOf[e.question.id] else { return }
            self.answers.append((m, e.correct, e.cardId))
        }
    }

    public var currentModule: Module? { runner.current.flatMap { moduleOf[$0.id] } }

    public func score(_ m: Module) -> Double? {
        let xs = answers.filter { $0.0 == m }
        guard !xs.isEmpty else { return nil }
        return Double(xs.filter(\.1).count) / Double(xs.count)
    }

    /// 定级。zeroBased = 用户直接选了“零基础”。
    public func level(zeroBased: Bool = false) -> Int {
        if zeroBased { return 0 }
        let kana = score(.kana) ?? 0
        let vocab = score(.vocabulary) ?? 0, sent = score(.sentences) ?? 0, gram = score(.grammar) ?? 0
        if kana < 0.6 { return 0 }
        if kana < 0.85 || (vocab + sent) / 2 < 0.6 { return 1 }
        if (vocab + sent + gram) / 3 < 0.75 { return 2 }
        return 3
    }

    public static let levelTitles = ["零基础", "认得部分假名", "能应付简单寒暄", "生存日语有基础"]

    /// 0、1 级从第一个单元开始；2 级跳过阶段 0；3 级再跳过阶段 1 的前三个单元（之后可以继续跳级测试）。
    func startUnit(level: Int) -> String {
        let units = learner.index.units
        switch level {
        case 2: return units.first { $0.stage == 1 }?.id ?? units[0].id
        case 3:
            let s1 = units.filter { $0.stage == 1 }
            return s1.count > 3 ? s1[3].id : (units.first { $0.stage == 2 }?.id ?? units[0].id)
        default: return units[0].id
        }
    }

    /// 完成测试：存结果、设起点、答对的假名记一次“良好”、跳过的单元标为已会。
    @discardableResult
    public func finish(zeroBased: Bool = false) -> PlacementResult {
        let lv = level(zeroBased: zeroBased)
        let start = startUnit(level: lv)
        var scores: [String: Double] = [:]
        for m in Module.allCases { if let s = score(m) { scores[m.rawValue] = s } }
        let t = learner.now()
        let result = PlacementResult(id: IDs.new(), at: t, level: lv, scores: scores, startUnitId: start, deviceId: learner.store.deviceId)
        try? learner.store.put(result)
        _ = learner.finish(runner)
        if !zeroBased {
            for (m, ok, id) in answers where m == .kana && ok {
                guard let id, let item = learner.index.items[id] else { continue }
                var card = learner.cards[id] ?? CardState(id: id, kind: item.kind, now: t)
                card = learner.fsrs.review(card, grade: .good, at: t)
                card.introducedAt = card.introducedAt ?? t
                card.recentCorrect = [true]
                try? learner.store.put(card)
            }
        }
        var s = learner.settings
        s.placementDone = true
        s.startUnitId = start
        learner.updateSettings(s)
        for u in learner.index.units.prefix(while: { $0.id != start }) { learner.markUnitKnown(u.id) }
        learner.reload()
        return result
    }
}
