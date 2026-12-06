import Foundation
import NimpoCore

// 自检：没有 Xcode 也能跑（swift run NimpoChecks）。每组打印 ✓ / ✗，有失败时退出码为 1。
// 用法：swift run NimpoChecks [Content 目录]

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var passes = 0
nonisolated(unsafe) var section = ""
nonisolated(unsafe) var notes: [String] = []

func check(_ cond: @autoclosure () -> Bool, _ msg: @autoclosure () -> String, line: Int = #line) {
    if cond() { passes += 1 } else { failures += 1; print("    ✗ \(msg())  (main.swift:\(line))") }
}

func near(_ a: Double, _ b: Double, _ eps: Double = 1e-4) -> Bool { abs(a - b) < eps }

func group(_ name: String, _ body: () throws -> Void) {
    section = name
    let before = failures
    do { try body() } catch { failures += 1; print("    ✗ 抛出错误：\(error)") }
    print((failures == before ? "✓ " : "✗ ") + name)
}

/// 可调的时钟：本地时间 2026-12-10（周四）10:00。
final class TestClock: @unchecked Sendable {
    var t: Date
    init() {
        var dc = DateComponents(); dc.year = 2026; dc.month = 12; dc.day = 10; dc.hour = 10
        t = Calendar.current.date(from: dc)!
    }
    func advance(days: Double) { t = t.addingTimeInterval(days * 86400) }
}

/// 每种题的正确作答。
func correctResponse(_ q: Question) -> Response {
    if !q.type.isScored { return .seen }
    if q.type == .match { return .match(wrong: []) }
    if q.type == .speak { return .speech(recognized: q.speechTarget ?? "", manualPass: false) }
    if !q.answerSequence.isEmpty { return .sequence(q.answerSequence) }
    if let a = q.answerId { return .choice(a) }
    if let a = q.accepted.first { return .text(a) }
    return .seen
}

func wrongResponse(_ q: Question) -> Response {
    if let a = q.answerId, let other = q.choices.first(where: { $0.id != a }) { return .choice(other.id) }
    if !q.answerSequence.isEmpty { return .sequence(q.answerSequence.reversed()) }
    if q.type == .match { return .match(wrong: [q.pairs[0].id]) }
    return .text("ぬぬぬぬぬぬぬぬぬ")
}

/// 跑完一个单元：全部答对（wrongFirst = 第一道计分题答错）。
@discardableResult
func play(_ r: SessionRunner, learner: Learner, ms: Int = 900, wrongFirst: Bool = false) -> StudySession {
    var first = true
    var guardCount = 0
    while let q = r.current, guardCount < 200 {
        guardCount += 1
        let resp = (wrongFirst && first && q.type.isScored) ? wrongResponse(q) : correctResponse(q)
        if q.type.isScored { first = false }
        _ = r.submit(resp, ms: ms)
        r.advance()
    }
    return learner.finish(r)
}

// MARK: - 内容

let args = CommandLine.arguments
let contentDir = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath + "/Content")
let course: Course
do {
    course = try Course.assemble(contentDir: contentDir)
} catch {
    print("读不到课程内容 \(contentDir.path)：\(error)")
    exit(2)
}
let index = CourseIndex(course)
print("课程：\(course.kana.count) 个假名，\(index.units.count) 个单元，\(index.allSentences.count) 句，\(index.allWords.count) 个词\n")

group("内容结构") {
    var ids = Set<String>()
    for k in course.kana { check(ids.insert(k.id).inserted, "重复 id \(k.id)") }
    for u in index.units {
        check(!u.lessons.isEmpty, "\(u.id) 没有课")
        for w in u.words { check(ids.insert(w.id).inserted, "重复 id \(w.id)") }
        for l in u.lessons {
            check(!l.sentences.isEmpty, "\(l.id) 没有句子")
            for wid in l.words { check(index.word(wid) != nil, "\(l.id) 引用了不存在的词 \(wid)") }
            for s in l.sentences {
                check(ids.insert(s.id).inserted, "重复 id \(s.id)")
                check(s.tokens.map(\.surface).joined() == s.ja, "\(s.id) 分词拼起来不等于原句")
                check(KanaText.hiragana(s.tokens.map(\.reading).joined()) == KanaText.hiragana(s.kana), "\(s.id) 读音拼起来不等于 kana")
                if let g = s.grammar { check(u.grammar.contains { $0.id == g }, "\(s.id) 的语法点 \(g) 不在本单元") }
                if let sw = s.swap { check(sw.token < s.tokens.count, "\(s.id) 替换位置越界") }
            }
        }
        if let d = u.dialogue {
            check(d.lines.contains { $0.isMine }, "\(d.id) 没有“我”的台词")
            for line in d.lines { check(line.tokens.map(\.surface).joined() == line.ja, "\(line.id) 分词拼起来不等于原句") }
        }
    }
    check(index.pathNodes.count >= index.units.count, "路径节点数不对")
}

// MARK: - FSRS

group("FSRS-5 排期") {
    let f = FSRS()
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    let fresh = CardState(id: "x", kind: .word, now: t)
    let expected: [(FSRS.Grade, Double)] = [(.again, 0.40255), (.hard, 1.18385), (.good, 3.173), (.easy, 15.69105)]
    for (g, s) in expected {
        let c = f.review(fresh, grade: g, at: t)
        check(near(c.stability, s), "首次 \(g) 稳定度 \(c.stability) ≠ \(s)")
        check((1...10).contains(c.difficulty), "难度越界 \(c.difficulty)")
        check(c.reps == 1 && c.lapses == 0, "首次作答 reps/lapses 不对")
    }
    let c1 = f.review(fresh, grade: .good, at: t)
    check(Int((c1.due.timeIntervalSince(t) / 86400).rounded()) == 3, "首次良好应 3 天后复习")
    let c2 = f.review(c1, grade: .good, at: c1.due)
    check(c2.stability > c1.stability * 2, "按时答对稳定度应明显增长：\(c1.stability) → \(c2.stability)")
    let c3 = f.review(c2, grade: .again, at: c2.due)
    check(c3.stability <= c2.stability, "忘了之后稳定度不应上升")
    check(c3.lapses == 1, "忘了应记一次 lapse")
    check(c3.due.timeIntervalSince(c2.due) < 86400 * 3, "忘了应很快再复习")
    let c4 = f.review(c1, grade: .good, at: t.addingTimeInterval(3600))
    check(c4.due.timeIntervalSince(c4.lastReview!) >= 86400, "答对至少隔一天")
    check(near(f.retrievability(elapsedDays: 10, stability: 10), 0.9, 1e-6), "S 天后回忆率应为 90%")
    check(near(f.interval(stability: 10), 10, 0.01), "目标 90% 时间隔约等于稳定度")
    let easy = f.review(fresh, grade: .easy, at: t), hard = f.review(fresh, grade: .hard, at: t)
    check(easy.difficulty < hard.difficulty, "容易的难度应低于困难")
}

// MARK: - 假名和读音

group("假名文本") {
    check(KanaText.hiragana("カタカナ") == "かたかな", "片假名转平假名")
    check(KanaText.katakana("ひらがな") == "ヒラガナ", "平假名转片假名")
    check(KanaText.moraCount("きょうと") == 3, "拗音算一拍")
    check(KanaText.moraCount("がっこう") == 4, "促音算一拍")
    check(KanaText.normalizeForSpeech("こんにちは。") == KanaText.normalizeForSpeech("こんにちわ"), "助词は按 wa 比")
    check(KanaText.normalizeForSpeech("コーヒー") == "こおひい", "长音符号展开：\(KanaText.normalizeForSpeech("コーヒー"))")
    check(near(KanaText.similarity("すみません", "すいません"), 0.8), "相似度")
    check(KanaText.similarity("", "") == 1, "空串相似度")
    check(KanaText.normalizeTyped("すみません。") == "すみません", "打字去标点")
    let chunks = KanaText.dictationChunks([Token(surface: "ありがとうございます", reading: "ありがとうございます"), Token(surface: "。", reading: "。")])
    check(chunks.count == 2 && chunks.joined() == "ありがとうございます", "听写分块：\(chunks)")
}

group("汉字转读音（开口题用）") {
    let cases = [("日本語", "にほんご"), ("駅はどこですか", "えきはどこですか"), ("水をください", "みずをください"), ("すみません", "すみません"),
                 ("明日は休みです", "あしたはやすみです"), ("500円です", "ごひゃくえんです"), ("全部で1,200円です", "ぜんぶでせんにひゃくえんです")]
    for (text, kana) in cases {
        let got = KanaText.normalizeTyped(KanaReading.hiragana(of: text))
        check(got == kana, "\(text) → \(got)，应为 \(kana)")
    }
    check(KanaReading.kanjiNumber(1200) == "千二百" && KanaReading.kanjiNumber(15) == "十五" && KanaReading.kanjiNumber(30000) == "三万", "数字转汉字")
    let hinted = KanaReading.hiragana(of: "今、何時ですか。", hints: [Token(surface: "今", reading: "いま"), Token(surface: "、", reading: "、"),
                                                            Token(surface: "何時", reading: "なんじ"), Token(surface: "ですか", reading: "ですか")])
    check(KanaText.normalizeTyped(hinted) == "いまなんじですか", "按课程读音：\(hinted)")
}

// MARK: - 出题

group("出题：所有内容都能出合法的题") {
    var b = QuestionBuilder(index: index, seed: 42)
    var speakMisses: [String] = []
    var rawMisses: [String] = []
    func validate(_ q: Question, _ label: String) {
        check(!q.cardIds.isEmpty, "\(label) 没有卡 id")
        if q.type.isScored {
            let fb = SessionRunner.evaluate(q, correctResponse(q))
            check(fb.correct, "\(label)（\(q.type.rawValue)）标准答案被判错")
        }
        if let a = q.answerId {
            check(q.choices.contains { $0.id == a }, "\(label) 正确选项不在选项里")
            check(q.choices.count >= 2, "\(label) 选项太少")
            check(Set(q.choices.map(\.text)).count == q.choices.count, "\(label) 有重复选项：\(q.choices.map(\.text))")
            let fb = SessionRunner.evaluate(q, wrongResponse(q))
            check(!fb.correct, "\(label) 错误选项被判对")
        }
        if !q.answerSequence.isEmpty {
            var pool = q.chips.map(\.text)
            let ok = q.answerSequence.allSatisfy { part in
                guard let i = pool.firstIndex(of: part) else { return false }
                pool.remove(at: i); return true
            }
            check(ok, "\(label) 拼块答案不在块里")
            check(q.chips.map(\.text) != q.answerSequence || q.chips.count == 1, "\(label) 拼块没打乱")
        }
        if q.type == .match { check(q.pairs.count >= 3, "\(label) 配对太少") }
    }
    for k in course.kana {
        validate(b.kanaReading(k), k.id)
        validate(b.listenKana(k), k.id)
    }
    for w in index.allWords {
        validate(b.wordMeaning(w), w.id)
        validate(b.listenWord(w), w.id)
        validate(b.typeWord(w), w.id)
    }
    for s in index.allSentences {
        validate(b.intro(s), s.id)
        validate(b.listenMeaning(s), s.id)
        validate(b.zhToJa(s), s.id)
        validate(b.dictation(s), s.id)
        validate(b.typeJa(s), s.id)
        if b.canOrder(s) { validate(b.order(s), s.id) }
        if b.canParticle(s) { validate(b.particle(s), s.id) }
        if b.canSpeak(s) {
            let q = b.speak(s)
            // 识别结果一般是带汉字的原句：转成读音后要能通过
            let fb = SessionRunner.evaluate(q, .speech(recognized: s.ja, manualPass: false))
            if !fb.correct { speakMisses.append("\(s.id) \(s.ja) → \(KanaReading.hiragana(of: s.ja, hints: s.tokens))") }
            // 不看课程分词、只靠系统分词器时的结果（识别结果写法和课程不同时会走到这里）
            let raw = KanaText.similarity(KanaText.normalizeForSpeech(KanaReading.hiragana(of: s.ja)), KanaText.normalizeForSpeech(s.kana))
            if raw < 0.8 { rawMisses.append("\(s.id) \(s.ja) → \(KanaReading.hiragana(of: s.ja))") }
        }
    }
    for u in index.units {
        if let d = u.dialogue {
            for i in d.lines.indices {
                validate(d.lines[i].isMine ? b.dialogueFill(d, lineIndex: i) : b.dialogueListen(d, lineIndex: i), d.lines[i].id)
            }
        }
        for l in u.lessons where l.words.count >= 3 {
            validate(b.match(l.words.compactMap(index.word)), l.id)
        }
    }
    // 系统读音和课程读音不同的句子（如 何 なに/なん）：识别结果对，但转读音时会差一点
    let rate = Double(speakMisses.count) / Double(max(1, index.allSentences.count))
    check(speakMisses.isEmpty, "开口题用原句自测失败：\(speakMisses.prefix(5))")
    _ = rate
    if !rawMisses.isEmpty { notes.append("不用课程读音时，系统分词器读不准 \(rawMisses.count) 句（识别写法和课程一致时不受影响）：\n      " + rawMisses.prefix(6).joined(separator: "\n      ")) }
    if !speakMisses.isEmpty { notes.append("开口题原句自测没通过 \(speakMisses.count) 句（读音转换差异，靠手动“我说对了”兜底）：\n      " + speakMisses.prefix(8).joined(separator: "\n      ")) }
}

group("复习出题覆盖每种卡") {
    var b = QuestionBuilder(index: index, seed: 7)
    let settings = Settings()
    var missing: [String] = []
    for (id, item) in index.items {
        let stage = item.unitId.flatMap { index.unitById[$0]?.stage } ?? 0
        if b.review(cardId: id, stage: stage, settings: settings) == nil { missing.append(id) }
        if b.review(cardId: id, stage: stage, settings: settings, quick: true) == nil { missing.append(id + "(quick)") }
    }
    check(missing.isEmpty, "这些卡出不了复习题：\(missing.prefix(10))")
}

// MARK: - 一节的流程

group("答题流程：答错重出、开口题两次不过换题") {
    var b = QuestionBuilder(index: index, seed: 3)
    let s = index.allSentences.first { $0.isMine && b.canSpeak($0) }!
    let r = SessionRunner(kind: .lesson, refId: nil, questions: [b.listenMeaning(s), b.speak(s)])
    var events: [AnswerEvent] = []
    r.onAnswer = { events.append($0) }
    var fbIdx = QuestionBuilder(index: index, seed: 9)
    r.fallback = { _ in fbIdx.listenMeaning(s) }
    let q1 = r.current!
    _ = r.submit(wrongResponse(q1), ms: 1000); r.advance()
    check(r.wrong.count == 1, "答错应记入错题")
    check(events.count == 1 && events[0].scheduling && !events[0].correct, "第一次作答应计入排期")
    // 开口题：第一次没说对可以重说，第二次换成听选题
    let fb1 = r.submit(.speech(recognized: "ぬぬぬ", manualPass: false), ms: 3000)
    check(!fb1.correct && fb1.canRetry, "开口题第一次没过应允许重说")
    check(r.current?.type == .speak, "还在开口题")
    _ = r.submit(.speech(recognized: "ぬぬぬ", manualPass: false), ms: 3000)
    check(r.current?.type == .listenMeaning, "两次没过应换成听选题")
    check(events.count == 1, "开口题没通过不写记录")
    _ = r.submit(correctResponse(r.current!), ms: 1000); r.advance()
    // 答错的第一题在最后重出一次
    check(r.current?.type == .listenMeaning && r.current?.id != q1.id, "答错的题应在最后重出")
    _ = r.submit(correctResponse(r.current!), ms: 1000)
    check(events.last?.scheduling == false, "重出的题不再计入排期")
    r.advance()
    check(r.isFinished, "应已结束")
    check(r.makeRecord(deviceId: "d").questions == 2, "重出的题不重复计分")
    // 手动“我说对了”
    var b2 = QuestionBuilder(index: index, seed: 5)
    let fbManual = SessionRunner.evaluate(b2.speak(s), .speech(recognized: "", manualPass: true))
    check(fbManual.correct, "手动通过应算对")
}

// MARK: - 学习者规则

func freshLearner(_ clock: TestClock) -> Learner {
    let L = Learner(index: index, store: RecordStore.inMemory())
    L.now = { clock.t }
    return L
}

group("定位测试") {
    let clock = TestClock()
    let L = freshLearner(clock)
    check(L.continuePlan().kind == .placement, "第一次打开应先做定位测试")
    let p = PlacementTest(learner: L)
    check(!p.runner.isFinished, "定位测试应有题")
    play(p.runner, learner: L)
    let res = p.finish()
    check(res.level == 3, "全对应定为最高档，实际 \(res.level)")
    check(L.settings.placementDone, "应标记已做定位")
    check(res.startUnitId != index.units[0].id, "全对不应从第一个单元开始")
    check(L.passedUnits.contains(index.units[0].id), "起点之前的单元算已会")
    let firstCard = index.cardIds(forUnit: index.units[0].id).first!
    check(L.cards[firstCard]?.status == .known, "跳过的单元里的卡标为已会")
    let dues = index.cardIds(forUnit: index.units[0].id).compactMap { L.cards[$0]?.due }
    let spread = Set(dues.map { L.clock.dayKey($0) }).count
    check(spread > 3, "跳过单元的验证日期应分散，实际 \(spread) 天")
    check(dues.allSatisfy { $0 >= clock.t.addingTimeInterval(29 * 86400) }, "验证至少 30 天后")

    let L0 = freshLearner(clock)
    let p0 = PlacementTest(learner: L0)
    let r0 = p0.finish(zeroBased: true)
    check(r0.level == 0 && r0.startUnitId == index.units[0].id, "零基础从第一个单元开始")
    check(L0.continuePlan().kind == .kana, "零基础定位后应先练假名，实际 \(L0.continuePlan().kind)")
}

group("微课、排期、每日上限") {
    let clock = TestClock()
    let L = freshLearner(clock)
    PlacementTest(learner: L).finish(zeroBased: true)

    // 假名练习：一行新假名
    let kanaRun = L.makeKanaPractice()
    play(kanaRun, learner: L, ms: 800)
    let seenKana = L.kanaProgress.seen
    check(seenKana >= 5, "做完一次假名练习应见过一行假名，实际 \(seenKana)")
    check(L.nextNewKana().first?.row != index.course.kana.first?.row, "下次应出下一行")

    guard case .lesson(_, let lessonId)? = L.currentNode else { check(false, "当前节点应是第一课"); return }
    check(lessonId == index.units[0].lessons[0].id, "当前节点应是第一课")
    let r = L.makeLesson(lessonId)!
    let before = r.makeRecord(deviceId: "d").questions
    check(before == 0, "开始时没有计分题")
    let s = play(r, learner: L, ms: 2000, wrongFirst: true)
    check(s.completed, "一节应完成")
    check(s.questions >= 10 && s.questions <= 16, "一节约 12 题，实际 \(s.questions)")
    check(L.completedLessons.contains(lessonId), "应记为学完")
    check(L.todayUnits == 2, "今天应算 2 个单元（假名 + 微课），实际 \(L.todayUnits)")
    let lessonCards = index.cardIds(forLesson: lessonId)
    check(lessonCards.allSatisfy { L.cards[$0]?.introducedAt != nil }, "课里的卡都应有首次学习时间")
    let wrongCard = r.wrong.first?.cardId
    if let w = wrongCard, let c = L.cards[w] {
        check(c.due < clock.t.addingTimeInterval(86400), "答错的卡应当天或次日复习")
    }
    let right = lessonCards.filter { $0 != wrongCard }.compactMap { L.cards[$0] }
    check(right.allSatisfy { $0.due >= clock.t.addingTimeInterval(86400 - 60) }, "答对的卡至少隔一天")
    check(L.newSentencesToday == index.units[0].lessons[0].sentences.count, "今天新句子数")

    // 新句子上限：设到 3 句后应拦住新课
    var st = L.settings; st.newSentencesPerDay = 1; L.updateSettings(st)
    check(L.newSentenceLimit == 3, "上限最低 3 句")
    check(L.newLessonBlockReason != nil, "超过每天新句子上限应暂停新课")
    if case .lesson = L.continuePlan().kind { check(false, "超过上限时“继续”不应给新课") }
    st.newSentencesPerDay = 30; L.updateSettings(st)
    check(L.newSentenceLimit == 12, "上限最高 12 句")

    // 第二天：复习
    clock.advance(days: 1.2)
    check(L.dueCount > 0, "第二天应有到期卡")
    if case .review = L.continuePlan().kind {} else { check(false, "有到期卡时“继续”应先复习，实际 \(L.continuePlan().kind)") }
    let rv = L.makeReview()
    play(rv, learner: L, ms: 1500)
    check(L.reviewsDoneToday > 0, "复习应计入今天的复习数")

    // 已经会了：30 天后验证，答对且够快就毕业
    let target = lessonCards.first { index.sentence($0) != nil }!
    L.markKnown(target)
    check(L.cards[target]?.status == .known, "已会状态")
    check(!L.dueCards().contains { $0.id == target }, "已会的卡 30 天内不出现")
    clock.advance(days: 31)
    check(L.dueCards().contains { $0.id == target }, "30 天后应出来验证")
    var b = QuestionBuilder(index: index, seed: 1)
    let vr = SessionRunner(kind: .review, refId: nil, questions: [b.listenMeaning(index.sentence(target)!)], startedAt: clock.t)
    vr.onAnswer = { L.handle($0) }
    play(vr, learner: L, ms: 2000)
    check(L.cards[target]?.status == .graduated, "验证通过应毕业，实际 \(String(describing: L.cards[target]?.status))")
    check(L.cards[target]!.due >= clock.t.addingTimeInterval(179 * 86400), "毕业后 180 天抽查")

    // 标记有问题：暂停
    let other = lessonCards.last!
    L.flag(other)
    clock.advance(days: 400)
    check(!L.dueCards().contains { $0.id == other }, "标记有问题的卡不出现")
    L.flag(other, on: false)
    check(L.cards[other]?.status == .active, "取消标记恢复")
}

group("断更不追债：到期超过 60 张暂停新课，每天复习最多 40 张") {
    let clock = TestClock()
    let L = freshLearner(clock)
    PlacementTest(learner: L).finish(zeroBased: true)
    let past = clock.t.addingTimeInterval(-10 * 86400)
    var cards: [CardState] = []
    for (i, w) in index.allWords.prefix(61).enumerated() {
        var c = CardState(id: w.id, kind: .word, now: past)
        c.reps = 1; c.stability = 2; c.difficulty = 5; c.lastReview = past
        c.due = past.addingTimeInterval(Double(i) * 60); c.introducedAt = past
        cards.append(c)
    }
    check(cards.count == 61, "需要至少 61 个词做测试，实际 \(cards.count)")
    try L.store.putAll(cards)
    L.reload()
    check(L.dueCount == 61, "到期 61 张")
    check(L.newContentLocked, "超过 60 张应暂停新内容")
    check(L.newLessonBlockReason != nil, "应给出暂停原因")
    let rv = L.makeReview(limit: 100)
    check(rv.current != nil, "复习应有题")
    play(rv, learner: L, ms: 1500)
    check(L.reviewsDoneToday == 40, "一次最多复习 40 张，实际 \(L.reviewsDoneToday)")
    check(L.reviewBudgetToday == 0, "今天复习额度用完")
    if case .review = L.continuePlan().kind { check(false, "额度用完后不应再给复习") }
    check(!L.newContentLocked, "复习后到期卡降到 60 以下，新内容恢复")
}

group("跳级测试和对话验收") {
    let clock = TestClock()
    let L = freshLearner(clock)
    PlacementTest(learner: L).finish(zeroBased: true)
    let u = index.units[1]
    let r = L.makeSkipTest(u.id)!
    check(r.passMark == 0.8, "跳级测试 80% 通过")
    let s = play(r, learner: L)
    check(s.passed == true, "全对应通过")
    check(L.passedUnits.contains(u.id), "通过后单元算已会")
    check(index.cardIds(forUnit: u.id).allSatisfy { L.cards[$0] != nil }, "单元里的卡都应建立")

    let failRun = L.makeSkipTest(index.units[0].id)!
    while let q = failRun.current { _ = failRun.submit(wrongResponse(q), ms: 1000); failRun.advance() }
    let fs = L.finish(failRun)
    check(fs.passed == false, "全错不通过")
    check(fs.questions == 10, "跳级测试 10 题且答错不重出，实际 \(fs.questions)")
    check(!L.passedUnits.contains(index.units[0].id), "没通过不算已会")

    let d = L.makeDialogue(index.units[0].id)!
    check(d.passMark == 0.7, "对话验收 70% 通过")
    let ds = play(d, learner: L)
    check(ds.passed == true, "对话验收通过")
    check(L.passedUnits.contains(index.units[0].id), "对话验收通过后单元算完成")
}

group("每周调整的硬规则") {
    check(HardRules.clampNewPerDay(1) == 3 && HardRules.clampNewPerDay(20) == 12, "新句子 3 到 12")
    check(HardRules.adjustNewPerDay(current: 6, reviewAccuracy: 0.75, onTime: true) == 3, "正确率低于 80% 减半")
    check(HardRules.adjustNewPerDay(current: 6, reviewAccuracy: 0.95, onTime: true) == 8, "高于 92% 且按时加 20%")
    check(HardRules.adjustNewPerDay(current: 6, reviewAccuracy: 0.95, onTime: false) == 6, "没按时不加")
    check(HardRules.adjustNewPerDay(current: 11, reviewAccuracy: 0.99, onTime: true) == 12, "不超过 12")
}

group("连续天数（每周一天机动日）、每日小结、统计") {
    let clock = TestClock()  // 周四
    let L = freshLearner(clock)
    func studied(daysAgo: Int) {
        let t = clock.t.addingTimeInterval(-Double(daysAgo) * 86400)
        try? L.store.put(StudySession(kind: .flash, startedAt: t, endedAt: t.addingTimeInterval(60), questions: 5, correct: 5, completed: true, deviceId: "d"))
    }
    for d in [0, 1, 2, 4, 5] { studied(daysAgo: d) }   // 3 天前（周一）没学：机动日
    L.reload()
    var st = L.streak()
    check(st.days == 5, "连续 5 天（中间一天机动），实际 \(st.days)")
    check(st.flexUsedThisWeek, "本周机动日已用")
    studied(daysAgo: 7); studied(daysAgo: 8)  // 6 天前没学：上周的机动日
    L.reload()
    st = L.streak()
    check(st.days == 7, "跨周各用一天机动，实际 \(st.days)")

    let L2 = freshLearner(clock)
    for d in [1, 2, 5] {
        let t = clock.t.addingTimeInterval(-Double(d) * 86400)
        try? L2.store.put(StudySession(kind: .flash, startedAt: t, endedAt: t, questions: 1, correct: 1, completed: true, deviceId: "d"))
    }
    L2.reload()
    check(L2.streak().days == 2, "今天还没学不算断；连着两天没学就断，实际 \(L2.streak().days)")
    check(freshLearner(clock).streak().days == 0, "没学过为 0")

    let summary = L.dailySummary()
    check(summary.count == 3, "每日小结三行")
    let stats = L.stats()
    check(stats.unitsByDay.count == 14, "最近 14 天")
    check(stats.todayUnits == 1, "今天 1 个单元")
    check(stats.skills.count == 4, "四项能力")
    check(L.suggestedReminderHours().count == 2, "两个提醒时段")
    let digest = L.weeklyDigest()
    check(JSONSerialization.isValidJSONObject(digest), "每周分析数据能转成 JSON")
}

// MARK: - 存储、设置、同步合并、备份

group("本机存储") {
    let store = RecordStore.inMemory()
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    var c = CardState(id: "w-1", kind: .word, now: t)
    c.stability = 3.5; c.recentCorrect = [true, false]
    try store.put(c)
    check(store.get(CardState.self, "w-1") == c, "存取一致")
    check(store.dirtyRows().count == 1, "新写入的是待同步")
    let rows = store.dirtyRows()
    var c2 = c; c2.updatedAt = t.addingTimeInterval(5); c2.stability = 9
    try store.put(c2)
    try store.markClean(rows)
    check(store.dirtyRows().count == 1, "同步途中又改过的记录不能标为已同步")
    try store.markClean(store.dirtyRows())
    check(store.dirtyRows().isEmpty, "标为已同步")
    try store.delete(.card, "w-1", at: t.addingTimeInterval(10))
    check(store.get(CardState.self, "w-1") == nil && store.all(CardState.self).isEmpty, "删除后读不到")
    check(store.row(.card, "w-1")?.deleted == true, "删除是软删除，能同步出去")
    check(!store.deviceId.isEmpty && store.deviceId == store.deviceId, "设备 id 固定")

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("nimpo-check-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: file) }
    let disk = try RecordStore.open(at: file)
    try disk.put(c)
    let id = disk.deviceId
    let reopened = try RecordStore.open(at: file)
    check(reopened.get(CardState.self, "w-1") == c, "写到磁盘后重开还在")
    check(reopened.deviceId == id, "重开后设备 id 不变")
}

group("同步合并规则") {
    let store = RecordStore.inMemory()
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    var local = CardState(id: "s-1", kind: .sentence, now: t); local.stability = 5
    try store.put(local)
    var older = local; older.updatedAt = t.addingTimeInterval(-100); older.stability = 1
    var newer = local; newer.updatedAt = t.addingTimeInterval(100); newer.stability = 20
    func row<R: Record>(_ r: R) throws -> StoredRow {
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys]
        return StoredRow(kind: R.kind, id: r.id, json: String(decoding: try e.encode(r), as: UTF8.self), version: r.version, deleted: false)
    }
    let olderMerged = try store.mergeRemote(row(older))
    check(olderMerged == false, "较旧的远端记录不覆盖本机")
    check(store.get(CardState.self, "s-1")?.stability == 5, "本机保持")
    let newerMerged = try store.mergeRemote(row(newer))
    check(newerMerged == true, "较新的远端记录覆盖本机")
    check(store.get(CardState.self, "s-1")?.stability == 20, "取较新的")
    let log = ReviewLog(cardId: "s-1", at: t, correct: true, grade: 3, ms: 900, questionType: "listenMeaning", deviceId: "a")
    let log2 = ReviewLog(cardId: "s-1", at: t, correct: false, grade: 1, ms: 900, questionType: "listenMeaning", deviceId: "b")
    try store.put(log)
    let log2Merged = try store.mergeRemote(row(log2))
    check(log2Merged == true, "另一台设备的作答记录追加")
    let logMerged = try store.mergeRemote(row(log))
    check(logMerged == false, "同一条记录不重复")
    check(store.count(.log) == 2, "两台设备的记录都在")
}

group("设置") {
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    var s = Settings()
    s.dailyGoal = 6; s.startUnitId = "u1-01"; s.reminderHours = [7, 21]
    let changed = s.records(changedFrom: Settings(), at: t)
    check(Set(changed.map(\.id)) == ["dailyGoal", "startUnitId", "reminderHours"], "只记改过的项：\(changed.map(\.id))")
    let back = Settings.from(s.records(changedFrom: nil, at: t))
    check(back.dailyGoal == 6 && back.startUnitId == "u1-01" && back.reminderHours == [7, 21], "设置能还原")
    check(Settings.from([]).dailyGoal == Settings().dailyGoal, "没有记录时用默认值")
    check(Settings().aiModelFast.hasPrefix("claude-") && !Settings().aiEnabled, "AI 默认关闭")
}

group("导出和导入") {
    let clock = TestClock()
    let L = freshLearner(clock)
    PlacementTest(learner: L).finish(zeroBased: true)
    play(L.makeKanaPractice(), learner: L)
    let data = try Backup.export(L.store, now: clock.t)
    let target = RecordStore.inMemory()
    let res = try Backup.importData(data, into: target, mode: .merge)
    check(res.added == L.store.allRows().count, "合并导入全部新增")
    check(target.count(.log) == L.store.count(.log) && target.count(.card) == L.store.count(.card), "数量一致")
    let again = try Backup.importData(data, into: target, mode: .merge)
    check(again.added == 0, "重复导入不会多出记录")
    let L2 = Learner(index: index, store: target); L2.now = { clock.t }
    check(L2.kanaProgress.seen == L.kanaProgress.seen && L2.settings.placementDone, "导入后进度一致")
    check(Backup.needsReminder(store: L.store, signedIn: false, now: clock.t), "没备份过、没登录：提醒备份")
    Backup.markExported(store: L.store, now: clock.t)
    check(!Backup.needsReminder(store: L.store, signedIn: false, now: clock.t), "刚备份过不提醒")
    check(!Backup.needsReminder(store: L.store, signedIn: true, now: clock.t.addingTimeInterval(30 * 86400)), "登录后不提醒")
    check((try? Backup.importData(Data("{}".utf8), into: target, mode: .merge)) == nil, "不是备份文件时报错")
}

group("日期：凌晨 4 点前算前一天，周一开始") {
    let clock = DayClock()
    var dc = DateComponents(); dc.year = 2026; dc.month = 12; dc.day = 8; dc.hour = 3
    let late = Calendar.current.date(from: dc)!
    check(clock.dayKey(late) == "2026-12-07", "凌晨 3 点算前一天：\(clock.dayKey(late))")
    dc.hour = 5
    check(clock.dayKey(Calendar.current.date(from: dc)!) == "2026-12-08", "5 点算当天")
    dc.day = 13; dc.hour = 12   // 周日
    let sunday = Calendar.current.date(from: dc)!
    dc.day = 7                  // 周一
    let monday = Calendar.current.date(from: dc)!
    check(clock.weekKey(sunday) == clock.weekKey(monday), "周日和同一周的周一同一周")
}

// MARK: - 两台设备经过（模拟的）同步服务器

/// 模拟 Supabase：鉴权接口 + PostgREST 的 records / devices 表，合并规则和 supabase/schema.sql 的触发器一致。
final class FakeSupabase: URLProtocol, @unchecked Sendable {
    struct Row { var kind: String; var id: String; var json: String; var version: Double; var deleted: Bool; var seq: Int64 }
    nonisolated(unsafe) static var rows: [String: [String: Row]] = [:]      // user -> "kind|id" -> row
    nonisolated(unsafe) static var devices: [String: [String: [String: Any]]] = [:]
    nonisolated(unsafe) static var seq: Int64 = 0
    nonisolated(unsafe) static var problems: [String] = []
    nonisolated(unsafe) static var pushCalls = 0
    nonisolated(unsafe) static var pullCalls = 0
    static let lock = NSLock()
    static let anonKey = "anon-test-key"

    static func reset() { lock.lock(); rows = [:]; devices = [:]; seq = 0; problems = []; pushCalls = 0; pullCalls = 0; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fake.supabase.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    static func session(_ uid: String) -> [String: Any] {
        ["access_token": "token-\(uid)", "refresh_token": "refresh-\(uid)", "expires_in": 3600,
         "user": ["id": uid, "email": "\(uid)@example.com"]]
    }

    func bodyData() -> Data? {
        if let b = request.httpBody { return b }
        guard let s = request.httpBodyStream else { return nil }
        s.open(); defer { s.close() }
        var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
        return d
    }

    func reply(_ code: Int, _ obj: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func startLoading() {
        FakeSupabase.lock.lock(); defer { FakeSupabase.lock.unlock() }
        let url = request.url!
        let path = url.path
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let body = bodyData().flatMap { try? JSONSerialization.jsonObject(with: $0) }
        if request.value(forHTTPHeaderField: "apikey") != FakeSupabase.anonKey { FakeSupabase.problems.append("缺 apikey：\(path)") }

        // 鉴权
        if path == "/auth/v1/otp" { return reply(200, [String: Any]()) }
        if path == "/auth/v1/verify" {
            let b = body as? [String: Any] ?? [:]
            guard b["type"] as? String == "email", b["token"] as? String == "123456", let email = b["email"] as? String else {
                return reply(403, ["msg": "Token has expired or is invalid"])
            }
            return reply(200, FakeSupabase.session(String(email.split(separator: "@")[0])))
        }
        if path == "/auth/v1/token" {
            let b = body as? [String: Any] ?? [:]
            guard q["grant_type"] == "refresh_token", let r = b["refresh_token"] as? String, r.hasPrefix("refresh-") else {
                return reply(400, ["error_description": "bad refresh"])
            }
            return reply(200, FakeSupabase.session(String(r.dropFirst("refresh-".count))))
        }

        // 数据接口要登录
        guard let auth = request.value(forHTTPHeaderField: "Authorization"), auth.hasPrefix("Bearer token-") else {
            return reply(401, ["message": "JWT expired"])
        }
        let uid = String(auth.dropFirst("Bearer token-".count))
        var mine = FakeSupabase.rows[uid] ?? [:]

        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/rest/v1/records"):
            FakeSupabase.pullCalls += 1
            let after = Int64((q["seq"] ?? "gt.0").replacingOccurrences(of: "gt.", with: "")) ?? 0
            let limit = Int(q["limit"] ?? "1000") ?? 1000
            if q["select"] == "id" { return reply(200, Array(mine.values.prefix(limit)).map { ["id": $0.id] }) }
            if q["order"] != "seq.asc" { FakeSupabase.problems.append("拉取没有按 seq 排序") }
            let out = mine.values.filter { $0.seq > after }.sorted { $0.seq < $1.seq }.prefix(limit)
            return reply(200, out.map { ["kind": $0.kind, "id": $0.id, "json": $0.json, "version": $0.version, "deleted": $0.deleted, "seq": $0.seq] as [String: Any] })
        case ("POST", "/rest/v1/records"):
            FakeSupabase.pushCalls += 1
            if q["on_conflict"] != "user_id,kind,id" { FakeSupabase.problems.append("on_conflict 不对：\(q["on_conflict"] ?? "")") }
            if !(request.value(forHTTPHeaderField: "Prefer") ?? "").contains("resolution=merge-duplicates") { FakeSupabase.problems.append("Prefer 缺 merge-duplicates") }
            for r in (body as? [[String: Any]]) ?? [] {
                guard let kind = r["kind"] as? String, let id = r["id"] as? String, let json = r["json"] as? String,
                      let version = r["version"] as? Double, let deleted = r["deleted"] as? Bool else {
                    FakeSupabase.problems.append("推送的行缺字段"); continue
                }
                if r["user_id"] != nil { FakeSupabase.problems.append("客户端不应自己填 user_id") }
                let key = "\(kind)|\(id)"
                if let old = mine[key] {
                    // 和 schema.sql 里的 records_merge 触发器一样
                    if ["log", "session", "placement"].contains(old.kind) { continue }
                    if version < old.version { continue }
                    if json == old.json && deleted == old.deleted && version == old.version { continue }
                }
                FakeSupabase.seq += 1
                mine[key] = Row(kind: kind, id: id, json: json, version: version, deleted: deleted, seq: FakeSupabase.seq)
            }
            FakeSupabase.rows[uid] = mine
            return reply(201, [Any]())
        case ("POST", "/rest/v1/devices"):
            if let b = body as? [String: Any], let d = b["device_id"] as? String {
                FakeSupabase.devices[uid, default: [:]][d] = b
            }
            return reply(201, [Any]())
        case ("GET", "/rest/v1/devices"):
            return reply(200, Array((FakeSupabase.devices[uid] ?? [:]).values))
        case ("POST", "/rest/v1/rpc/delete_my_account"):
            FakeSupabase.rows[uid] = nil
            FakeSupabase.devices[uid] = nil
            return reply(204, [String: Any]())
        default:
            FakeSupabase.problems.append("没有这个接口：\(request.httpMethod ?? "") \(path)")
            return reply(404, ["message": "not found"])
        }
    }
}

func asyncGroup(_ name: String, _ body: () async throws -> Void) async {
    section = name
    let before = failures
    do { try await body() } catch { failures += 1; print("    ✗ 抛出错误：\(error)") }
    print((failures == before ? "✓ " : "✗ ") + name)
}

await asyncGroup("两台设备同步（模拟服务器）") {
    FakeSupabase.reset()
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [FakeSupabase.self]
    let http = URLSession(configuration: cfg)
    let client = SupabaseClient(config: SupabaseConfig(url: URL(string: "https://fake.supabase.test")!, anonKey: FakeSupabase.anonKey), http: http)

    // 登录：邮箱验证码
    try await client.sendEmailCode("me@example.com")
    let bad = try? await client.verifyEmailCode(email: "me@example.com", code: "000000")
    check(bad == nil, "验证码错误时登录失败")
    let session = try await client.verifyEmailCode(email: "me@example.com", code: "123456")
    check(session.userId == "me" && session.accessToken == "token-me", "验证码登录拿到令牌")
    let refreshed = try await client.refresh(session)
    check(refreshed.userId == "me" && !refreshed.needsRefresh, "刷新令牌")

    let clock = TestClock()
    let mac = freshLearner(clock)
    let phone = freshLearner(clock)
    let macSync = SyncEngine(store: mac.store, client: client)
    let phoneSync = SyncEngine(store: phone.store, client: client)

    // Mac 上做定位、学一节
    PlacementTest(learner: mac).finish(zeroBased: true)
    play(mac.makeKanaPractice(), learner: mac)
    let firstLesson = index.units[0].lessons[0].id
    if let r = mac.makeLesson(firstLesson) { play(r, learner: mac, wrongFirst: true) }
    let macRecords = mac.store.allRows().count
    check(!macSync.hasSynced(userId: "me"), "第一次同步前：没同步过")
    let r1 = try await macSync.sync(session: session, deviceName: "Mac", platform: "Mac")
    check(r1.pushed == macRecords && r1.pulled == 0, "Mac 第一次同步推上去全部 \(macRecords) 条，实际推 \(r1.pushed) 拉 \(r1.pulled)")
    check(mac.store.dirtyCount == 0, "推完没有待同步的")
    check(macSync.hasSynced(userId: "me"), "同步后记下游标")

    // iPhone 登录同一个账号
    let r2 = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
    phone.reload()
    check(r2.pulled == macRecords && r2.merged == macRecords, "iPhone 拉下全部记录：拉 \(r2.pulled) 合并 \(r2.merged)")
    check(phone.settings.placementDone && phone.settings.startUnitId == mac.settings.startUnitId, "定位结果同步到 iPhone")
    check(phone.cards.count == mac.cards.count, "卡片数一致：\(phone.cards.count) vs \(mac.cards.count)")
    // 存储里的时间精确到毫秒，和内存里的比要留一点误差
    check(phone.cards.allSatisfy { kv in
        guard let m = mac.cards[kv.key] else { return false }
        return abs(m.due.timeIntervalSince(kv.value.due)) < 0.01 && near(m.stability, kv.value.stability)
    }, "每张卡的排期一致")
    check(phone.todayUnits == mac.todayUnits && phone.streak().days == mac.streak().days, "今日单元和连续天数一致")

    // 什么都没改再同步：不拉不推
    let r3 = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
    check(r3.pulled == 0 && r3.pushed == 0, "没有改动时不拉不推：拉 \(r3.pulled) 推 \(r3.pushed)")

    // 通勤路上在 iPhone 复习，同时 Mac 改了设置
    clock.advance(days: 1)
    play(phone.makeReview(limit: 10), learner: phone)
    if let r = phone.makeLesson(index.units[0].lessons[1].id) { play(r, learner: phone) }
    var ms = mac.settings; ms.dailyGoal = 5; mac.updateSettings(ms)
    clock.t = clock.t.addingTimeInterval(60)
    var ps = phone.settings; ps.dailyGoal = 6; phone.updateSettings(ps)     // 后改的
    _ = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
    let r4 = try await macSync.sync(session: session, deviceName: "Mac", platform: "Mac")
    mac.reload()
    check(r4.merged > 0, "Mac 收到 iPhone 的改动")
    check(mac.settings.dailyGoal == 6, "同一项设置两边都改：取后改的（6），实际 \(mac.settings.dailyGoal)")
    _ = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
    phone.reload()
    check(phone.settings.dailyGoal == 6, "iPhone 也是 6")
    check(mac.store.count(.log) == phone.store.count(.log), "作答记录两边一样多：\(mac.store.count(.log)) vs \(phone.store.count(.log))")
    check(mac.store.count(.session) == phone.store.count(.session), "学习记录两边一样多")
    check(mac.cards.allSatisfy { phone.cards[$0.key]?.due == $0.value.due }, "合并后每张卡的排期一致")
    check(mac.todayUnits == phone.todayUnits, "今日单元一致")

    // 旧版本不能覆盖服务器上的新版本
    if let (id, card) = mac.cards.first(where: { $0.value.reps > 0 }) {
        var stale = card; stale.updatedAt = card.updatedAt.addingTimeInterval(-3600); stale.stability = 0.01
        let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys]
        let row = StoredRow(kind: .card, id: id, json: String(decoding: try e.encode(stale), as: UTF8.self), version: stale.version, deleted: false)
        try await client.push([row], deviceId: "old-device", token: session.accessToken)
        let r5 = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
        phone.reload()
        check(r5.pulled == 0, "旧版本被服务器丢弃，不会再发给其他设备")
        check(phone.cards[id]?.stability == card.stability, "卡片保持新版本")
    }

    // 大量记录：分页拉取和分批推送
    var logs: [ReviewLog] = []
    for i in 0..<1234 {
        logs.append(ReviewLog(cardId: "kana-h-a", at: clock.t.addingTimeInterval(Double(i)), correct: i % 3 != 0, grade: 3, ms: 900,
                              questionType: "kanaReading", deviceId: "bulk"))
    }
    try mac.store.putAll(logs)
    FakeSupabase.pushCalls = 0
    let r6 = try await macSync.sync(session: session, deviceName: "Mac", platform: "Mac")
    check(r6.pushed == 1234 && FakeSupabase.pushCalls == 5, "1234 条分 5 批推送：推 \(r6.pushed)，\(FakeSupabase.pushCalls) 批")
    FakeSupabase.pullCalls = 0
    let r7 = try await phoneSync.sync(session: session, deviceName: "iPhone", platform: "iPhone")
    check(r7.pulled == 1234 && FakeSupabase.pullCalls == 3, "1234 条分 3 页拉取：拉 \(r7.pulled)，\(FakeSupabase.pullCalls) 页")
    check(phone.store.count(.log) == mac.store.count(.log), "大量记录后两边一致")

    // 设备列表
    let devs = try await client.devices(token: session.accessToken)
    check(devs.count == 2 && Set(devs.map(\.platform)) == ["Mac", "iPhone"], "设备列表有 Mac 和 iPhone：\(devs.map(\.name))")

    // 第三台设备：用账号里的替换本机
    let ipad = freshLearner(clock)
    try ipad.store.put(ReviewLog(cardId: "kana-h-i", at: clock.t, correct: true, grade: 3, ms: 800, questionType: "kanaReading", deviceId: "ipad"))
    let n = try await SyncEngine(store: ipad.store, client: client).replaceLocalWithAccount(session: session)
    ipad.reload()
    check(n == mac.store.allRows().count && ipad.store.count(.log) == mac.store.count(.log), "替换本机后和账号一致：\(n) 条")
    check(SyncEngine(store: ipad.store, client: client).hasSynced(userId: "me"), "替换后记下游标")
    let r8 = try await SyncEngine(store: ipad.store, client: client).sync(session: session, deviceName: "iPad", platform: "iPhone")
    check(r8.pulled == 0 && r8.pushed == 0, "替换后再同步不重复拉推")

    // 另一个账号看不到这些数据
    let other = try await client.verifyEmailCode(email: "other@example.com", code: "123456")
    let otherCount = try await client.countRecords(token: other.accessToken)
    let myCount = try await client.countRecords(token: session.accessToken)
    check(otherCount == 0 && myCount > 0, "账号之间互相看不到记录")

    // 令牌失效
    let expired = AuthSession(accessToken: "garbage", refreshToken: "x", expiresAt: Date(), userId: "me", email: nil)
    do {
        _ = try await macSync.sync(session: expired, deviceName: "Mac", platform: "Mac")
        check(false, "令牌失效应报错")
    } catch let e as CloudError {
        check(e.isAuthFailure, "令牌失效识别为需要重新登录：\(e)")
    }

    // 删除账号
    try await client.deleteAccount(token: session.accessToken)
    let afterDelete = try await client.countRecords(token: session.accessToken)
    check(afterDelete == 0, "删除账号后云端没有记录")
    check(mac.store.allRows().count > 0, "删除账号不动本机记录")

    check(FakeSupabase.problems.isEmpty, "请求格式：\(FakeSupabase.problems.prefix(3))")

    // Google 登录的地址（PKCE）
    let verifier = PKCE.verifier()
    let gurl = client.googleAuthorizeURL(redirect: "nimpo://login-callback", codeChallenge: PKCE.challenge(for: verifier))
    let gq = Dictionary(uniqueKeysWithValues: (URLComponents(url: gurl, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    check(gurl.path == "/auth/v1/authorize" && gq["provider"] == "google", "Google 登录走 /auth/v1/authorize?provider=google")
    check(gq["redirect_to"] == "nimpo://login-callback" && gq["code_challenge_method"] == "s256" && gq["code_challenge"]?.isEmpty == false,
          "带回调地址和 PKCE：\(gq)")
    check(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "PKCE 计算和标准示例一致")
}

group("Claude 请求格式（不联网）") {
    func body(_ req: URLRequest) -> [String: Any] { (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any] ?? [:] }
    let schema: [String: Any] = ["type": "object", "properties": ["reply": ["type": "string"]], "required": ["reply"], "additionalProperties": false]
    var s = Settings(); s.aiEnabled = true
    let c = AIClient(config: AIConfig(settings: s, apiKey: "sk-test"))
    let fast = try c.anthropicRequest(system: "SYS", messages: [AIMessage(role: "user", text: "hi")], schema: schema, tier: .fast, effort: "low")
    let fb = body(fast)
    check(fast.url?.absoluteString == "https://api.anthropic.com/v1/messages", "官方地址")
    check(fast.value(forHTTPHeaderField: "x-api-key") == "sk-test" && fast.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21", "密钥和版本头")
    check(fb["model"] as? String == "claude-haiku-5-5" && fb["max_tokens"] as? Int == 16000, "快速档用 Haiku 5.5")
    check(fb["temperature"] == nil && fb["top_p"] == nil && fb["top_k"] == nil, "不发 temperature/top_p/top_k")
    let oc = fb["output_config"] as? [String: Any]
    check(oc?["effort"] as? String == "low" && (oc?["format"] as? [String: Any])?["type"] as? String == "json_schema", "按 JSON Schema 输出")
    check(((fb["system"] as? [[String: Any]])?.first?["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral", "提示词带缓存标记")
    check(fb["fallbacks"] == nil && fast.value(forHTTPHeaderField: "anthropic-beta") == nil, "Haiku 不开服务端兜底")
    check(fb["thinking"] == nil, "快速档不开思考")

    let chat = try c.anthropicRequest(system: "SYS", messages: [], schema: schema, tier: .chat, effort: "low")
    check(body(chat)["model"] as? String == "claude-sonnet-5-5" && body(chat)["fallbacks"] as? String == "default"
          && chat.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01", "Sonnet 5.5 开服务端兜底")
    let deep = try c.anthropicRequest(system: "SYS", messages: [], schema: schema, tier: .deep, effort: "medium")
    let db = body(deep)
    check(db["model"] as? String == "claude-opus-5-5" && db["fallbacks"] as? String == "default", "Opus 5.5 开服务端兜底")
    check((db["thinking"] as? [String: Any])?["type"] as? String == "adaptive", "每周分析开自适应思考")

    var proxied = s; proxied.aiBaseURL = "https://proxy.example.com/"
    let p = try AIClient(config: AIConfig(settings: proxied, apiKey: "k")).anthropicRequest(system: "S", messages: [], schema: schema, tier: .chat, effort: "low")
    check(p.url?.absoluteString == "https://proxy.example.com/v1/messages" && body(p)["fallbacks"] == nil, "自定义地址时不发兜底参数")

    var usage: [String: Int] = [:]
    let ok = Data(#"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":"..."},{"type":"text","text":"{\"reply\":\"こんにちは\"}"}],"usage":{"input_tokens":10,"output_tokens":5}}"#.utf8)
    let text = try AIClient.parseAnthropic(ok, usage: &usage)
    check(AIClient.parseJSONObject(text)?["reply"] as? String == "こんにちは" && usage["input_tokens"] == 10, "只取文字块、记下用量")
    let refusal = Data(#"{"stop_reason":"refusal","content":[]}"#.utf8)
    check((try? AIClient.parseAnthropic(refusal, usage: &usage)) == nil, "拒答报错")
    do { _ = try AIClient.parseAnthropic(refusal, usage: &usage) } catch { check(error as? AIError == .refused, "拒答是 refused") }
    let cut = Data(#"{"stop_reason":"max_tokens","content":[{"type":"text","text":"{\"re"}]}"#.utf8)
    do { _ = try AIClient.parseAnthropic(cut, usage: &usage); check(false, "截断应报错") } catch { check(error as? AIError == .truncated, "截断是 truncated") }
    check(AIClient.parseJSONObject("```json\n{\"a\":1}\n```")?["a"] as? Int == 1, "能去掉 ``` 包裹")
}

// MARK: - 检查更新

group("检查更新：版本信息、比较、提醒、安装方式") {
    // scripts/make-site.sh 生成的 version.json 的样子
    let json = #"""
    {"build": 13, "version": "1.0", "published": "2026-12-06T01:00:00Z", "notes": "  加了检查更新 ",
     "page": "https://mingshanhe.github.io/Nimpo/", "dmg": "https://github.com/MingshanHe/Nimpo/releases/download/build-13/Nimpo.dmg",
     "ipa": "https://github.com/MingshanHe/Nimpo/releases/download/build-13/Nimpo-unsigned.ipa",
     "manifest": "https://mingshanhe.github.io/Nimpo/manifest.plist"}
    """#
    let f = try UpdateFeed.decode(Data(json.utf8))
    check(f.build == 13 && f.version == "1.0" && f.notes == "加了检查更新", "读出构建号、版本、说明")
    check(f.published == ISO8601DateFormatter().date(from: "2026-12-06T01:00:00Z"), "读出发布时间")
    check(f.dmg?.lastPathComponent == "Nimpo.dmg" && f.manifest?.lastPathComponent == "manifest.plist" && f.page != nil && f.ipa != nil, "读出下载地址")

    let loose = try UpdateFeed.decode(Data(#"{"build": "14", "published": "昨天", "dmg": "http://example.com/a.dmg", "manifest": "file:///tmp/m.plist", "notes": ""}"#.utf8))
    check(loose.build == 14 && loose.published == nil && loose.notes == nil, "可选项格式不对就当没有")
    check(loose.dmg == nil && loose.manifest == nil, "只认 https 链接")
    let local = try UpdateFeed.decode(Data(#"{"build": 2, "dmg": "file:///tmp/Nimpo.dmg"}"#.utf8), allowFileURLs: true)
    check(local.dmg?.isFileURL == true, "本机测试可以用 file:// 链接")
    check((try? UpdateFeed.decode(Data(#"{"build": 0}"#.utf8))) == nil, "构建号不对时报错")
    check((try? UpdateFeed.decode(Data("<html>404</html>".utf8))) == nil, "不是 JSON 时报错")

    check(UpdatePolicy.isNewer(f, than: 12) && !UpdatePolicy.isNewer(f, than: 13) && !UpdatePolicy.isNewer(f, than: 14), "比较构建号")
    check(!UpdatePolicy.isNewer(f, than: nil), "不知道自己第几版（swift run）时不算有新版本")
    check(!UpdatePolicy.isNewer(f, than: 202612061530) && UpdatePolicy.isLocalBuild(202612061530), "本机编译的（日期构建号）不提示更新")
    check(UpdatePolicy.label(version: "1.0", build: 12) == "1.0（第 12 版）" && UpdatePolicy.label(version: "1.0", build: 202612061530) == "1.0（本机编译）"
          && UpdatePolicy.label(version: "", build: nil) == "1.0（开发版）", "版本显示")

    let now = f.published!.addingTimeInterval(2 * 3600)
    check(UpdatePolicy.shouldAutoCheck(lastCheck: nil, now: now), "没查过就查")
    check(!UpdatePolicy.shouldAutoCheck(lastCheck: now.addingTimeInterval(-3600), now: now), "1 小时内不重复查")
    check(UpdatePolicy.shouldAutoCheck(lastCheck: now.addingTimeInterval(-7 * 3600), now: now), "超过 6 小时再查")

    func prompt(_ ch: InstallChannel, current: Int? = 12, snoozed: Int? = nil, snoozedAgo: Double = 0, at t: Date = now) -> Bool {
        UpdatePolicy.shouldPrompt(f, current: current, channel: ch, snoozedBuild: snoozed,
                                  snoozedAt: snoozed == nil ? nil : t.addingTimeInterval(-snoozedAgo), now: t)
    }
    check(prompt(.dmg) && prompt(.adhoc) && prompt(.sideload), "有新版本时提醒")
    check(!prompt(.dmg, current: 13) && !prompt(.dev), "已是最新、开发版不提醒")
    check(!prompt(.store) && !InstallChannel.store.checksFeed && !InstallChannel.dev.checksFeed,
          "App Store / TestFlight 版不检查、不提醒（由系统更新，App Store 不允许 App 自己更新）")
    check(prompt(.dmg, at: f.published!.addingTimeInterval(60)), "发布后马上提醒")
    check(!prompt(.dmg, snoozed: 13, snoozedAgo: 86400), "点了「以后再说」3 天内不再提醒同一版")
    check(prompt(.dmg, snoozed: 13, snoozedAgo: 4 * 86400), "3 天后再提醒")
    check(prompt(.dmg, snoozed: 12, snoozedAgo: 3600), "又有更新的版本时照样提醒")

    check(UpdatePolicy.installURL(manifest: f.manifest!)?.absoluteString
          == "itms-services://?action=download-manifest&url=https://mingshanhe.github.io/Nimpo/manifest.plist", "网页安装链接")

    // 描述文件：签了名的数据中间夹着 plist
    func profile(getTaskAllow: Bool, devices: Int, allDevices: Bool = false) -> Data {
        var d = Data([0x30, 0x82, 0x1d, 0xff, 0x06, 0x09])
        var plist: [String: Any] = ["ExpirationDate": Date(timeIntervalSince1970: 1_800_000_000),
                                    "Entitlements": ["get-task-allow": getTaskAllow, "application-identifier": "TEAM.com.mingshanhe.nimpo"]]
        if devices > 0 { plist["ProvisionedDevices"] = (0..<devices).map { "0000\($0)" } }
        if allDevices { plist["ProvisionsAllDevices"] = true }
        d.append(try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
        d.append(Data([0xa0, 0x82, 0x0b, 0x00, 0xff]))
        return d
    }
    let adhoc = ProvisioningProfile.parse(profile(getTaskAllow: false, devices: 1))
    check(adhoc?.channel == .adhoc && adhoc?.deviceCount == 1, "ad hoc 描述文件 → 网页安装版")
    check(adhoc?.expiration == Date(timeIntervalSince1970: 1_800_000_000), "读出描述文件到期时间")
    check(ProvisioningProfile.parse(profile(getTaskAllow: true, devices: 3))?.channel == .sideload, "开发描述文件（免费 Apple ID、Xcode）→ 侧载版")
    check(ProvisioningProfile.parse(profile(getTaskAllow: false, devices: 0, allDevices: true))?.channel == .adhoc, "企业分发也能网页安装")
    check(ProvisioningProfile.parse(Data("not a profile".utf8)) == nil, "不是描述文件时返回空")
}

// MARK: - 截图用的演示记录

group("演示记录（App Store 截图用）") {
    let L = Learner(index: index, store: RecordStore.inMemory())
    let now = Date()
    DemoData.seed(L, now: now)
    let st = L.streak()
    check(st.days >= 7, "演示记录连续天数应不少于 7 天，实际 \(st.days)")
    check(L.completedLessons.count >= 8, "演示记录应学完不少于 8 节，实际 \(L.completedLessons.count)")
    check(L.now().timeIntervalSince(now) < 60, "演示完时钟换回现在")
    if case .lesson(_, let id)? = L.currentNode, let r = L.makeLesson(id) {
        DemoData.skip(r, to: .speak)
        check(r.current?.type == .speak, "能停在「跟着说」这道题上")
    } else {
        check(false, "演示记录之后应还有下一节新课，实际 \(String(describing: L.currentNode))，学完 \(L.completedLessons.count) 节，连续 \(st.days) 天")
    }
}

// MARK: - 结果

print("")
for n in notes { print("提示：\(n)") }
print("\n\(passes) 项通过，\(failures) 项失败")
exit(failures == 0 ? 0 : 1)
