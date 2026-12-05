import Foundation

/// 从课程内容出题。只用课程里已有的东西，不现编句子。
public struct QuestionBuilder {
    public let index: CourseIndex
    public var rng: SeededRandom
    static let particles = ["は", "が", "を", "に", "で", "へ", "と", "も", "の", "か", "ね", "よ", "から", "まで"]

    public init(index: CourseIndex, seed: UInt64 = UInt64.random(in: 0...UInt64.max)) {
        self.index = index
        rng = SeededRandom(seed: seed)
    }

    // MARK: 假名

    public mutating func kanaIntro(_ k: Kana) -> Question {
        var q = Question(type: .kanaIntro, cardIds: [k.id])
        q.prompt = k.char; q.audio = k.id
        q.answerText = k.romaji
        q.explanation = "\(k.char) 读 \(k.romaji)。\(k.isHiragana ? "平假名" : "片假名")，\(rowName(k))。"
        return q
    }

    public mutating func kanaReading(_ k: Kana) -> Question {
        var q = Question(type: .kanaReading, cardIds: [k.id])
        q.prompt = k.char; q.audio = k.id
        let pool = index.course.kana.filter { $0.script == k.script && $0.romaji != k.romaji && $0.group == k.group }
        var opts = pickDistinct(pool.map(\.romaji), count: 3, preferring: similarRomaji(k.romaji))
        opts.append(k.romaji)
        opts.shuffle(using: &rng)
        q.choices = opts.map { Choice(id: $0, text: $0) }
        q.answerId = k.romaji
        q.answerText = k.romaji
        q.explanation = "\(k.char) 读 \(k.romaji)。"
        return q
    }

    public mutating func listenKana(_ k: Kana) -> Question {
        var q = Question(type: .listenKana, cardIds: [k.id])
        q.audio = k.id
        let confusable = confusables(of: k)
        let pool = index.course.kana.filter { $0.script == k.script && $0.char != k.char && $0.group == k.group }
        var picked = Array(confusable.filter { c in pool.contains { $0.char == c } }.prefix(2))
        for c in pool.map(\.char).shuffled(using: &rng) where picked.count < 3 && !picked.contains(c) { picked.append(c) }
        picked.append(k.char)
        picked.shuffle(using: &rng)
        q.choices = picked.map { Choice(id: $0, text: $0) }
        q.answerId = k.char
        q.answerText = k.char
        q.explanation = "听到的是 \(k.char)（\(k.romaji)）。"
        return q
    }

    // MARK: 词

    public mutating func wordMeaning(_ w: Word) -> Question {
        var q = Question(type: .wordMeaning, cardIds: [w.id])
        q.prompt = w.ja
        q.promptTokens = [Token(surface: w.ja, reading: w.kana)]
        q.audio = w.id
        q.choices = meaningChoices(correct: w.zh, from: wordPool(near: w).map(\.zh))
        q.answerId = w.zh
        q.answerText = w.zh
        q.explanation = "\(w.ja)\(w.ja != w.kana ? "（\(w.kana)）" : "")：\(w.zh)"
        return q
    }

    public mutating func listenWord(_ w: Word) -> Question {
        var q = wordMeaning(w)
        q.type = .listenWord
        q.prompt = ""; q.promptTokens = nil
        q.answerTokens = [Token(surface: w.ja, reading: w.kana)]
        return q
    }

    public mutating func match(_ words: [Word]) -> Question {
        let ws = Array(words.prefix(5))
        var q = Question(type: .match, cardIds: ws.map(\.id))
        q.pairs = ws.map { MatchPair(id: $0.id, left: $0.ja, leftSub: $0.ja != $0.kana ? $0.kana : nil, right: $0.zh) }
        q.answerText = ws.map { "\($0.ja)＝\($0.zh)" }.joined(separator: "　")
        q.explanation = "把日语和意思连起来。"
        return q
    }

    // MARK: 句子

    public mutating func intro(_ s: Sentence) -> Question {
        var q = Question(type: .intro, cardIds: [s.id])
        q.audio = s.id; q.hasSlowAudio = true
        q.prompt = s.ja; q.promptTokens = s.tokens
        q.translation = s.zh
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.explanation = sentenceExplanation(s)
        q.grammarId = s.grammar
        q.speakerRole = s.isMine ? "你说" : "对方说"
        return q
    }

    public mutating func listenMeaning(_ s: Sentence) -> Question {
        var q = Question(type: .listenMeaning, cardIds: [s.id])
        q.audio = s.id; q.hasSlowAudio = true
        q.choices = meaningChoices(correct: s.zh, from: sentencePool(near: s).map(\.zh))
        q.answerId = s.zh
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        q.grammarId = s.grammar
        return q
    }

    public mutating func zhToJa(_ s: Sentence) -> Question {
        var q = Question(type: .zhToJa, cardIds: [s.id])
        q.prompt = s.zh
        var others = sentencePool(near: s).filter { $0.ja != s.ja }.shuffled(using: &rng)
        var opts: [Choice] = []
        // 用可替换词造一个“像但不对”的选项更有区分度；这里只用课程里已有的句子，保证每个选项都是对的日语
        for o in others.prefix(3) { opts.append(Choice(id: o.id, text: o.ja, tokens: o.tokens)) }
        if opts.count < 3 { others = [] }
        opts.append(Choice(id: s.id, text: s.ja, tokens: s.tokens))
        opts.shuffle(using: &rng)
        q.choices = opts
        q.answerId = s.id
        q.audio = s.id
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        q.grammarId = s.grammar
        return q
    }

    public func canOrder(_ s: Sentence) -> Bool { s.tokens.filter { !$0.isPunctuation }.count >= 3 }

    public mutating func order(_ s: Sentence) -> Question {
        var q = Question(type: .order, cardIds: [s.id])
        q.prompt = s.zh
        let parts = s.tokens.filter { !$0.isPunctuation }
        q.answerSequence = parts.map(\.surface)
        q.chips = parts.enumerated().map { Choice(id: "c\($0.offset)", text: $0.element.surface, sub: $0.element.hasKanji ? $0.element.reading : nil) }
        q.chips.shuffle(using: &rng)
        if q.chips.map(\.text) == q.answerSequence, q.chips.count > 1 { q.chips.reverse() }
        q.audio = s.id
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        q.grammarId = s.grammar
        return q
    }

    public func canParticle(_ s: Sentence) -> Bool { s.tokens.contains { $0.isParticle } }

    public mutating func particle(_ s: Sentence) -> Question {
        var q = Question(type: .particle, cardIds: [s.id])
        let idxs = s.tokens.indices.filter { s.tokens[$0].isParticle }
        // 优先挖掉 か/ね/よ 以外的助词，语法价值更高
        let core = idxs.filter { !["か", "ね", "よ"].contains(s.tokens[$0].surface) }
        let pick = (core.isEmpty ? idxs : core).randomElement(using: &rng)!
        let answer = s.tokens[pick].surface
        var toks = s.tokens
        toks[pick] = Token(surface: "（　）", reading: "（　）")
        q.promptTokens = toks
        q.prompt = toks.map(\.surface).joined()
        var opts = pickDistinct(QuestionBuilder.particles.filter { $0 != answer }, count: 3, preferring: ["は", "が", "を", "に", "で"])
        opts.append(answer)
        opts.shuffle(using: &rng)
        q.choices = opts.map { Choice(id: $0, text: $0) }
        q.answerId = answer
        q.audio = s.id
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = "这里用「\(answer)」。" + sentenceExplanation(s)
        q.grammarId = s.grammar
        return q
    }

    public mutating func dictation(_ s: Sentence) -> Question {
        var q = Question(type: .dictation, cardIds: [s.id])
        q.audio = s.id; q.hasSlowAudio = true
        let chunks = KanaText.dictationChunks(s.tokens)
        q.answerSequence = chunks
        var chips = chunks.enumerated().map { Choice(id: "c\($0.offset)", text: $0.element) }
        let others = sentencePool(near: s).filter { $0.id != s.id }.flatMap { KanaText.dictationChunks($0.tokens) }
            .filter { !chunks.contains($0) }
        for (i, extra) in pickDistinct(others, count: 2, preferring: []).enumerated() {
            chips.append(Choice(id: "x\(i)", text: extra))
        }
        q.chips = chips.shuffled(using: &rng)
        q.answerText = s.kana; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        return q
    }

    public mutating func typeJa(_ s: Sentence) -> Question {
        var q = Question(type: .typeJa, cardIds: [s.id])
        q.prompt = s.zh
        q.accepted = [KanaText.normalizeTyped(s.kana), KanaText.normalizeTyped(s.ja)]
        q.audio = s.id
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        return q
    }

    public mutating func typeWord(_ w: Word) -> Question {
        var q = Question(type: .typeJa, cardIds: [w.id])
        q.prompt = w.zh
        q.accepted = [KanaText.normalizeTyped(w.kana), KanaText.normalizeTyped(w.ja)]
        q.audio = w.id
        q.answerText = w.ja; q.answerTokens = [Token(surface: w.ja, reading: w.kana)]
        q.explanation = "\(w.zh)：\(w.ja)\(w.ja != w.kana ? "（\(w.kana)）" : "")"
        return q
    }

    /// 4 拍以上的句子才出开口题。
    public func canSpeak(_ s: Sentence) -> Bool { KanaText.moraCount(s.kana) >= 4 }

    public mutating func speak(_ s: Sentence) -> Question {
        var q = Question(type: .speak, cardIds: [s.id])
        q.prompt = s.ja; q.promptTokens = s.tokens
        q.audio = s.id; q.hasSlowAudio = true
        q.speechTarget = s.kana
        q.answerText = s.ja; q.answerTokens = s.tokens
        q.translation = s.zh
        q.explanation = sentenceExplanation(s)
        return q
    }

    public mutating func dialogueFill(_ d: Dialogue, lineIndex i: Int) -> Question {
        let line = d.lines[i]
        var q = Question(type: .dialogueFill, cardIds: [line.id])
        q.context = Array(d.lines[max(0, i - 3)..<i])
        let pool = index.units.compactMap(\.dialogue).flatMap(\.lines).filter { $0.isMine && $0.ja != line.ja }
        let sameDialogue = d.lines.filter { $0.isMine && $0.ja != line.ja }
        var opts: [Choice] = []
        for o in (sameDialogue + pool.shuffled(using: &rng)).prefix(8) where opts.count < 3 && !opts.contains(where: { $0.text == o.ja }) {
            opts.append(Choice(id: o.id, text: o.ja, tokens: o.tokens))
        }
        opts.append(Choice(id: line.id, text: line.ja, tokens: line.tokens))
        opts.shuffle(using: &rng)
        q.choices = opts
        q.answerId = line.id
        q.audio = line.id
        q.answerText = line.ja; q.answerTokens = line.tokens
        q.translation = line.zh
        q.explanation = "\(line.role)：\(line.zh)"
        return q
    }

    public mutating func dialogueListen(_ d: Dialogue, lineIndex i: Int) -> Question {
        let line = d.lines[i]
        var q = Question(type: .listenMeaning, cardIds: [line.id])
        q.audio = line.id; q.hasSlowAudio = true
        q.context = Array(d.lines[max(0, i - 2)..<i])
        let others = index.units.compactMap(\.dialogue).flatMap(\.lines).map(\.zh).filter { $0 != line.zh }
        q.choices = meaningChoices(correct: line.zh, from: d.lines.map(\.zh).filter { $0 != line.zh } + others)
        q.answerId = line.zh
        q.answerText = line.ja; q.answerTokens = line.tokens
        q.translation = line.zh
        q.explanation = "\(line.role) 说：\(line.zh)"
        q.speakerRole = line.role
        return q
    }

    // MARK: 按卡出题（复习、闪练用）

    /// 为一张卡挑一种合适的题型。stage 决定能不能出键盘题。
    public mutating func review(cardId: String, stage: Int, settings: Settings, quick: Bool = false) -> Question? {
        guard let item = index.items[cardId] else { return nil }
        switch item {
        case .kana(let k):
            return Bool.random(using: &rng) ? kanaReading(k) : listenKana(k)
        case .word(let w, _):
            var kinds: [Int] = [0, 1]
            if !quick && stage >= settings.keyboardFromStage { kinds.append(2) }
            switch kinds.randomElement(using: &rng)! {
            case 0: return wordMeaning(w)
            case 1: return listenWord(w)
            default: return typeWord(w)
            }
        case .sentence(let s, _, _):
            var kinds: [QuestionType] = [.listenMeaning, .zhToJa]
            if !quick {
                if canOrder(s) { kinds.append(.order) }
                if canParticle(s) { kinds.append(.particle) }
                kinds.append(.dictation)
                if settings.speakingEnabled && s.isMine && canSpeak(s) { kinds.append(.speak) }
                if stage >= settings.keyboardFromStage { kinds.append(.typeJa) }
            }
            switch kinds.randomElement(using: &rng)! {
            case .zhToJa: return zhToJa(s)
            case .order: return order(s)
            case .particle: return particle(s)
            case .dictation: return dictation(s)
            case .speak: return speak(s)
            case .typeJa: return typeJa(s)
            default: return listenMeaning(s)
            }
        }
    }

    // MARK: 辅助

    func sentenceExplanation(_ s: Sentence) -> String {
        var parts = ["「\(s.ja)」\(s.zh)"]
        if let g = s.grammar.flatMap({ index.grammar[$0] }) { parts.append("\(g.pattern)：\(g.zh)") }
        if let n = s.note { parts.append(n) }
        return parts.joined(separator: "\n")
    }

    func sentencePool(near s: Sentence) -> [Sentence] {
        let unitId: String? = { if case .sentence(_, _, let u)? = index.items[s.id] { u } else { nil } }()
        let same = unitId.flatMap { index.unitById[$0] }?.lessons.flatMap(\.sentences) ?? []
        return same.count >= 6 ? same : same + index.allSentences
    }

    func wordPool(near w: Word) -> [Word] {
        let unitId: String? = { if case .word(_, let u)? = index.items[w.id] { u } else { nil } }()
        let same = unitId.flatMap { index.unitById[$0] }?.words ?? []
        return same.count >= 6 ? same : same + index.allWords
    }

    mutating func meaningChoices(correct: String, from pool: [String]) -> [Choice] {
        var opts = pickDistinct(pool.filter { $0 != correct }, count: 3, preferring: [])
        opts.append(correct)
        opts.shuffle(using: &rng)
        return opts.map { Choice(id: $0, text: $0) }
    }

    mutating func pickDistinct(_ pool: [String], count: Int, preferring: [String]) -> [String] {
        var out: [String] = []
        for p in preferring.shuffled(using: &rng) where pool.contains(p) && !out.contains(p) && out.count < count { out.append(p) }
        for p in pool.shuffled(using: &rng) where !out.contains(p) && out.count < count { out.append(p) }
        return out
    }

    func similarRomaji(_ r: String) -> [String] {
        let pairs: [[String]] = [["shi", "chi", "tsu", "su"], ["ra", "na", "ma"], ["ne", "re", "wa"], ["nu", "me", "mu"],
                                 ["ru", "ro", "ra"], ["sa", "chi", "ki"], ["ha", "ho", "ma"], ["so", "n", "tsu"], ["ku", "he", "ko"]]
        return pairs.first { $0.contains(r) } ?? []
    }

    func confusables(of k: Kana) -> [String] {
        let sets: [[String]] = [["し", "ち", "じ"], ["つ", "す", "ず"], ["ぬ", "め", "む"], ["わ", "れ", "ね"], ["る", "ろ"],
                                ["さ", "ち", "き"], ["は", "ほ", "ば", "ぱ"], ["か", "が"], ["た", "だ"], ["こ", "ご"], ["と", "ど"],
                                ["シ", "ツ", "ン", "ソ"], ["ク", "ケ", "タ"], ["ウ", "ワ", "フ"], ["メ", "ヌ"], ["コ", "ユ"]]
        return sets.first { $0.contains(k.char) }?.filter { $0 != k.char } ?? []
    }

    func rowName(_ k: Kana) -> String {
        let rows = ["a": "あ行", "k": "か行", "s": "さ行", "t": "た行", "n": "な行", "h": "は行", "m": "ま行",
                    "y": "や行", "r": "ら行", "w": "わ行", "nn": "拨音"]
        switch k.group {
        case "voiced": return k.row == "p" ? "半浊音" : "浊音"
        case "yoon": return "拗音"
        default: return rows[k.row] ?? ""
        }
    }
}
