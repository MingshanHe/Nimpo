import Foundation

/// 学习系统的核心：管卡片、排期、路径、出哪一节。界面只调用这里，不自己算。
public final class Learner: @unchecked Sendable {
    public let index: CourseIndex
    public let store: RecordStore
    public var fsrs = FSRS()
    public var clock = DayClock()
    public var now: () -> Date = { Date() }
    public private(set) var cards: [String: CardState] = [:]
    public private(set) var sessions: [StudySession] = []
    public private(set) var placements: [PlacementResult] = []
    public private(set) var settings = Settings()

    // 规则里的常数（方案第四、五、八节）
    public static let knownVerifyDays = 30.0
    public static let graduateStability = 180.0
    public static let graduatedCheckDays = 180.0
    public static let dueLimitForNew = 60
    public static let maxReviewsPerDay = 40
    public static let kanaTargetMs = 1500.0

    public init(index: CourseIndex, store: RecordStore) {
        self.index = index
        self.store = store
        reload()
    }

    /// 从存储重新读一遍（启动、同步之后）。
    public func reload() {
        cards = Dictionary(store.all(CardState.self).map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.version >= b.version ? a : b })
        sessions = store.all(StudySession.self).sorted { $0.startedAt < $1.startedAt }
        placements = store.all(PlacementResult.self).sorted { $0.at < $1.at }
        settings = Settings.from(store.all(SettingRecord.self))
        index.setNotes(store.all(NoteRecord.self))
    }

    // MARK: - 随手记

    public var notes: [NoteRecord] { store.all(NoteRecord.self).filter { !$0.deleted }.sorted { $0.createdAt > $1.createdAt } }

    /// 存一条解析好的随手记，并马上排进复习（优先于课程内容）。
    @discardableResult
    public func saveNote(_ note: NoteRecord) -> NoteRecord {
        var n = note
        n.updatedAt = now()
        try? store.put(n)
        index.setNotes(store.all(NoteRecord.self))
        if let s = n.sentence, cards[s.id] == nil {
            let t = now()
            var card = fsrs.review(CardState(id: s.id, kind: .sentence, now: t), grade: .hard, at: t)
            card.due = t
            card.introducedAt = t
            save(card)
        }
        return n
    }

    public func deleteNote(_ id: String) {
        guard var n = store.get(NoteRecord.self, id) else { return }
        n.deleted = true
        n.updatedAt = now()
        try? store.put(n)
        if let s = n.sentence, var c = cards[s.id] {
            c.status = .flagged; c.updatedAt = now(); save(c)
        }
        index.setNotes(store.all(NoteRecord.self))
    }

    public func updateSettings(_ new: Settings) {
        let changed = new.records(changedFrom: settings, at: now())
        try? store.putAll(changed)
        settings = new
    }

    // MARK: - 作答

    /// 一次作答：写日志；计入排期的才更新卡片。
    public func handle(_ e: AnswerEvent) {
        let t = now()
        let grade = gradeFor(e)
        let log = ReviewLog(id: IDs.new(), cardId: e.cardId, at: t, correct: e.correct, grade: e.scheduling ? grade.rawValue : 0,
                            ms: e.ms, questionType: e.question.type.rawValue, chosen: e.chosen,
                            expected: e.question.answerText, sessionId: e.sessionId, deviceId: store.deviceId)
        try? store.put(log)
        guard index.items[e.cardId] != nil else { return }
        var card = cards[e.cardId] ?? CardState(id: e.cardId, kind: index.items[e.cardId]!.kind, now: t)
        if card.introducedAt == nil && e.scheduling { card.introducedAt = t }
        card.recentCorrect = Array((card.recentCorrect + [e.correct]).suffix(8))
        if e.correct {
            let ms = Double(e.ms)
            card.avgMs = card.avgMs.map { $0 * 0.6 + ms * 0.4 } ?? ms
        }
        if e.scheduling {
            card = schedule(card, grade: grade, correct: e.correct, fast: isFast(e), at: t)
        }
        card.updatedAt = t
        save(card)
    }

    func gradeFor(_ e: AnswerEvent) -> FSRS.Grade {
        guard e.correct else { return .again }
        return isFast(e) ? .good : .hard
    }

    /// 够不够快：假名 1.5 秒（过关标准），其他题按题型给宽一些的时间。
    func isFast(_ e: AnswerEvent) -> Bool {
        let limit: Int
        switch e.question.type {
        case .kanaReading, .listenKana: limit = 3000
        case .wordMeaning, .listenWord: limit = 6000
        case .listenMeaning, .zhToJa, .particle, .dialogueFill: limit = 12000
        case .order, .dictation, .match: limit = 25000
        case .typeJa: limit = 40000
        default: limit = 20000
        }
        return e.ms <= limit
    }

    /// 方案里的卡片规则：已经会了、毕业、抽查。
    func schedule(_ c: CardState, grade: FSRS.Grade, correct: Bool, fast: Bool, at t: Date) -> CardState {
        var card = c
        switch card.status {
        case .flagged:
            return card
        case .known:
            // 30 天后的验证：答对且够快就毕业，否则回到正常排期
            if correct && fast {
                card.status = .graduated
                card.stability = max(card.stability, Learner.graduateStability)
                card.lastReview = t
                card.due = t.addingTimeInterval(Learner.graduatedCheckDays * 86400)
                card.reps += 1
                return card
            }
            card.status = .active
            card = fsrs.review(card, grade: grade, at: t)
        case .graduated:
            if correct {
                card.lastReview = t
                card.due = t.addingTimeInterval(Learner.graduatedCheckDays * 86400)
                card.reps += 1
                return card
            }
            card.status = .active
            card = fsrs.review(card, grade: .again, at: t)
        case .active:
            card = fsrs.review(card, grade: grade, at: t)
            if card.stability > Learner.graduateStability {
                card.status = .graduated
                card.due = t.addingTimeInterval(Learner.graduatedCheckDays * 86400)
            }
        }
        return card
    }

    func save(_ card: CardState) {
        cards[card.id] = card
        try? store.put(card)
    }

    /// 答题反馈里的“已经会了”：30 天内不再出现，到时验证一次。
    public func markKnown(_ cardId: String, extraDays: Int = 0) {
        guard let item = index.items[cardId] else { return }
        let t = now()
        var card = cards[cardId] ?? CardState(id: cardId, kind: item.kind, now: t)
        card.status = .known
        card.due = t.addingTimeInterval((Learner.knownVerifyDays + Double(extraDays)) * 86400)
        if card.reps == 0 { card.reps = 1; card.lastReview = t; card.stability = 30; card.difficulty = 3 }
        card.updatedAt = t
        save(card)
    }

    /// “这句有问题”：暂停这张卡。
    public func flag(_ cardId: String, on: Bool = true) {
        guard let item = index.items[cardId] else { return }
        let t = now()
        var card = cards[cardId] ?? CardState(id: cardId, kind: item.kind, now: t)
        card.status = on ? .flagged : .active
        card.updatedAt = t
        save(card)
    }

    public var flaggedCards: [CardState] { cards.values.filter { $0.status == .flagged } }

    // MARK: - 复习

    /// 到期要做的卡：正常到期、30 天验证、毕业抽查。新卡不算。
    public func dueCards(at t: Date? = nil) -> [CardState] {
        let t = t ?? now()
        return cards.values.filter { c in
            c.reps > 0 && c.status != .flagged && c.due <= t && index.items[c.id] != nil
        }.sorted { a, b in
            // 随手记优先，其次越可能忘的越先复习
            let na = index.isNote(a.id), nb = index.isNote(b.id)
            if na != nb { return na }
            let ra = fsrs.retrievability(elapsedDays: t.timeIntervalSince(a.lastReview ?? t) / 86400, stability: max(a.stability, 0.1))
            let rb = fsrs.retrievability(elapsedDays: t.timeIntervalSince(b.lastReview ?? t) / 86400, stability: max(b.stability, 0.1))
            return ra < rb
        }
    }

    public var dueCount: Int { dueCards().count }

    /// 某个时间之后的作答日志。
    public func logs(since t: Date) -> [ReviewLog] {
        let rows = (try? store.db.run("SELECT json FROM records WHERE kind = 'log' AND deleted = 0 AND version >= ?",
                                      [.double(t.timeIntervalSince1970 * 1000)])) ?? []
        return rows.compactMap { r in r.first?.string.flatMap { try? RecordStore.decoder.decode(ReviewLog.self, from: Data($0.utf8)) } }
    }

    /// 今天已经做过的复习：计入排期、且不是今天新学的卡。
    public var reviewsDoneToday: Int {
        let start = clock.startOfDay(now())
        return logs(since: start).filter { log in
            log.grade > 0 && (cards[log.cardId]?.introducedAt ?? .distantPast) < start
        }.count
    }

    public var reviewBudgetToday: Int { max(0, Learner.maxReviewsPerDay - reviewsDoneToday) }

    /// 断更不追债：到期卡超过 60 张时暂停新内容。
    public var newContentLocked: Bool { dueCount > Learner.dueLimitForNew }

    /// 今天已经新学的句子数（硬规则：每天 3 到 12 句）。
    public var newSentencesToday: Int {
        let start = clock.startOfDay(now())
        return cards.values.filter { $0.kind == .sentence && !index.isNote($0.id) && ($0.introducedAt ?? .distantPast) >= start }.count
    }

    public var newSentenceLimit: Int { HardRules.clampNewPerDay(settings.newSentencesPerDay) }

    // MARK: - 路径

    public enum NodeStatus: Sendable, Equatable { case done, current, locked }

    public var completedLessons: Set<String> {
        Set(sessions.filter { $0.kind == .lesson && $0.completed }.compactMap(\.refId))
    }

    /// 已经算“会了”的单元：定位测试起点之前的、跳级测试通过的、对话验收通过的。
    public var passedUnits: Set<String> {
        var out = Set<String>()
        if let start = settings.startUnitId, let i = index.units.firstIndex(where: { $0.id == start }) {
            out.formUnion(index.units[..<i].map(\.id))
        }
        for s in sessions where (s.kind == .skipTest || s.kind == .dialogue) && s.passed == true {
            if s.kind == .skipTest, let u = s.refId { out.insert(u) }
            if s.kind == .dialogue, let d = s.refId, let u = index.units.first(where: { $0.dialogue?.id == d }) { out.insert(u.id) }
        }
        return out
    }

    public var skippedUnits: Set<String> {
        var out = Set<String>()
        if let start = settings.startUnitId, let i = index.units.firstIndex(where: { $0.id == start }) {
            out.formUnion(index.units[..<i].map(\.id))
        }
        for s in sessions where s.kind == .skipTest && s.passed == true { if let u = s.refId { out.insert(u) } }
        return out
    }

    /// 路径上的下一个节点（当前节点）。
    public var currentNode: PathNodeRef? {
        let done = completedLessons, passed = passedUnits
        for node in index.pathNodes where !passed.contains(node.unitId) {
            switch node {
            case .lesson(_, let l): if !done.contains(l) { return node }
            case .dialogue: return node
            }
        }
        return nil
    }

    public func status(of node: PathNodeRef) -> NodeStatus {
        if passedUnits.contains(node.unitId) { return .done }
        if case .lesson(_, let l) = node, completedLessons.contains(l) { return .done }
        return node == currentNode ? .current : .locked
    }

    public var currentUnit: Unit? {
        currentNode.flatMap { index.unitById[$0.unitId] }
    }

    public var currentStage: Int { currentUnit?.stage ?? index.units.last?.stage ?? 0 }

    public func stage(ofCard id: String) -> Int {
        index.items[id]?.unitId.flatMap { index.unitById[$0]?.stage } ?? 0
    }

    /// 新课能不能上，不能的话说明原因。
    public var newLessonBlockReason: String? {
        if newContentLocked { return "到期复习超过 \(Learner.dueLimitForNew) 张，先复习，新课暂停" }
        if newSentencesToday >= newSentenceLimit {
            return "今天的新句子已到上限（\(newSentenceLimit) 句），明天继续；可以在设置里调高到 12 句"
        }
        return nil
    }

    // MARK: - 假名支线

    public struct KanaProgress: Sendable {
        public var mastered: Int
        public var seen: Int
        public var total: Int
        public var passed: Bool
    }

    /// 达标：清音和浊音每个都答过、最近正确率 90% 以上、平均 1.5 秒内。
    public func isKanaMastered(_ k: Kana) -> Bool {
        guard let c = cards[k.id] else { return false }
        if c.status == .graduated || c.status == .known { return true }
        guard c.recentCorrect.count >= 3, let acc = c.recentAccuracy, let ms = c.avgMs else { return false }
        return acc >= 0.9 && ms <= Learner.kanaTargetMs
    }

    public var kanaProgress: KanaProgress {
        let basic = index.basicKana
        let mastered = basic.filter(isKanaMastered).count
        let seen = basic.filter { cards[$0.id] != nil }.count
        return KanaProgress(mastered: mastered, seen: seen, total: basic.count, passed: mastered == basic.count)
    }

    /// 还没见过的假名，按行的顺序，一次一行。平假名先学完再学片假名。
    public func nextNewKana() -> [Kana] {
        let unseen = index.course.kana.filter { cards[$0.id] == nil }
        guard let first = unseen.first else { return [] }
        return Array(unseen.filter { $0.script == first.script && $0.row == first.row }.prefix(6))
    }

    /// 弱项假名：见过但没达标的，正确率低、慢的排前面。
    public func weakKana(limit: Int) -> [Kana] {
        index.course.kana.filter { cards[$0.id] != nil && !isKanaMastered($0) }
            .sorted { a, b in
                let ca = cards[a.id]!, cb = cards[b.id]!
                return (ca.recentAccuracy ?? 0, -(ca.avgMs ?? 9999)) < (cb.recentAccuracy ?? 0, -(cb.avgMs ?? 9999))
            }
            .prefix(limit).map { $0 }
    }

    // MARK: - 出一节

    func builder() -> QuestionBuilder { QuestionBuilder(index: index) }

    /// 开口题做不了时换成听选题。
    func fallback(_ q: Question) -> Question? {
        guard let id = q.cardId, let s = index.sentence(id) else { return nil }
        var b = builder()
        return b.listenMeaning(s)
    }

    func wire(_ r: SessionRunner) -> SessionRunner {
        r.onAnswer = { [weak self] e in self?.handle(e) }
        r.fallback = { [weak self] q in self?.fallback(q) }
        return r
    }

    /// 一节新微课：先听新句子再做题，约 12 题。relearn = 重温学过的节点，不影响排期。
    public func makeLesson(_ lessonId: String, relearn: Bool = false) -> SessionRunner? {
        guard let lesson = index.lessons[lessonId] else { return nil }
        var b = builder()
        let stage = index.lessonUnit[lessonId].flatMap { index.unitById[$0]?.stage } ?? 0
        let words = lesson.words.compactMap(index.word)
        var qs: [Question] = []
        var practice: [Question] = []
        for (i, s) in lesson.sentences.enumerated() {
            qs.append(b.intro(s))
            // 每句介绍完马上一题：对方说的话练听，自己说的话练说
            qs.append(s.isMine ? (b.canOrder(s) ? b.order(s) : b.zhToJa(s)) : b.listenMeaning(s))
            switch i % 3 {
            case 0: if b.canParticle(s) { practice.append(b.particle(s)) } else { practice.append(b.zhToJa(s)) }
            case 1: practice.append(b.dictation(s))
            default: practice.append(s.isMine ? b.listenMeaning(s) : b.zhToJa(s))
            }
        }
        if settings.speakingEnabled, let s = lesson.sentences.last(where: { $0.isMine && b.canSpeak($0) }) {
            practice.append(b.speak(s))
        }
        if stage >= settings.keyboardFromStage, let s = lesson.sentences.first(where: { $0.isMine }) {
            practice.append(b.typeJa(s))
        }
        if words.count >= 3 { practice.append(b.match(words)) }
        for w in words.prefix(2) { practice.append(b.listenWord(w)) }
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        practice.shuffle(using: &rng)
        let target = 12
        let scoredSoFar = qs.filter { $0.type.isScored }.count
        qs += practice.prefix(max(0, target - scoredSoFar + 2))
        return wire(SessionRunner(kind: relearn ? .relearn : .lesson, refId: lessonId, questions: qs, startedAt: now()))
    }

    /// 复习：到期的卡，每张一题。
    public func makeReview(limit: Int = 20) -> SessionRunner {
        var b = builder()
        let cap = min(limit, max(reviewBudgetToday, 5))
        let qs = dueCards().prefix(cap).compactMap { b.review(cardId: $0.id, stage: stage(ofCard: $0.id), settings: settings) }
        return wire(SessionRunner(kind: .review, refId: nil, questions: Array(qs), startedAt: now()))
    }

    /// 1 分钟闪练：5 道快题；没有到期的就从学过的里抽。
    public func makeFlash() -> SessionRunner {
        var b = builder()
        var ids = dueCards().prefix(5).map(\.id)
        if ids.count < 5 {
            let learned = cards.values.filter { $0.reps > 0 && $0.status == .active && !ids.contains($0.id) }
                .sorted { $0.due < $1.due }.prefix(5 - ids.count).map(\.id)
            ids += learned
        }
        if ids.isEmpty { ids = nextNewKana().prefix(3).map(\.id) }
        let qs = ids.compactMap { b.review(cardId: $0, stage: stage(ofCard: $0), settings: settings, quick: true) }
        return wire(SessionRunner(kind: .flash, refId: nil, questions: qs, startedAt: now()))
    }

    /// 假名练习：一行新假名（先看字听音）加弱项，约 12 题。
    public func makeKanaPractice() -> SessionRunner {
        var b = builder()
        var qs: [Question] = []
        let fresh = kanaProgress.passed ? [] : nextNewKana().prefix(5).map { $0 }
        for k in fresh { qs.append(b.kanaIntro(k)); qs.append(b.kanaReading(k)) }
        let weak = weakKana(limit: 12 - fresh.count)
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        var mixed: [Question] = []
        for k in weak { mixed.append(Bool.random(using: &rng) ? b.listenKana(k) : b.kanaReading(k)) }
        for k in fresh { mixed.append(b.listenKana(k)) }
        mixed.shuffle(using: &rng)
        qs += mixed.prefix(max(0, 12 - fresh.count))
        if qs.isEmpty {
            // 全部达标：抽查 8 个
            for k in index.basicKana.shuffled(using: &rng).prefix(8) { qs.append(b.kanaReading(k)) }
        }
        return wire(SessionRunner(kind: .kana, refId: nil, questions: qs, startedAt: now()))
    }

    /// 跳级测试：2 分钟左右的 10 题，80% 通过就把整个单元标为已会。
    public func makeSkipTest(_ unitId: String) -> SessionRunner? {
        guard let unit = index.unitById[unitId] else { return nil }
        var b = builder()
        var rng = SeededRandom(seed: UInt64.random(in: 0...UInt64.max))
        let sentences = unit.lessons.flatMap(\.sentences).shuffled(using: &rng)
        var qs: [Question] = []
        for (i, s) in sentences.prefix(7).enumerated() {
            switch i % 3 {
            case 0: qs.append(b.listenMeaning(s))
            case 1: qs.append(b.canParticle(s) ? b.particle(s) : b.zhToJa(s))
            default: qs.append(b.zhToJa(s))
            }
        }
        for w in unit.words.shuffled(using: &rng).prefix(3) { qs.append(b.wordMeaning(w)) }
        let r = SessionRunner(kind: .skipTest, refId: unitId, questions: qs, startedAt: now())
        r.passMark = 0.8
        return wire(r)
    }

    /// 对话验收：对方的话练听懂，自己的话选出下一句。70% 通过。
    public func makeDialogue(_ unitId: String) -> SessionRunner? {
        guard let d = index.unitById[unitId]?.dialogue else { return nil }
        var b = builder()
        var qs: [Question] = []
        for (i, line) in d.lines.enumerated() {
            qs.append(line.isMine ? b.dialogueFill(d, lineIndex: i) : b.dialogueListen(d, lineIndex: i))
        }
        let r = SessionRunner(kind: .dialogue, refId: d.id, questions: qs, startedAt: now())
        r.passMark = 0.7
        return wire(r)
    }

    /// 结束一节：存单元记录；跳级测试通过就把单元里的卡标为已会。
    @discardableResult
    public func finish(_ r: SessionRunner) -> StudySession {
        let rec = r.makeRecord(deviceId: store.deviceId, now: now())
        // 只做了介绍、没有作答就退出的不记
        if rec.questions > 0 || rec.completed {
            try? store.put(rec)
            sessions.append(rec)
        }
        if r.kind == .skipTest, r.passed == true, let u = r.refId {
            markUnitKnown(u)
        }
        return rec
    }

    /// 单元跳过（跳级测试、定位测试）：单元里的卡 30 天后开始验证，分散到之后 30 天里，不会一天全部到期。
    public func markUnitKnown(_ unitId: String) {
        let ids = index.cardIds(forUnit: unitId).filter { (cards[$0]?.reps ?? 0) == 0 }
        for id in ids { markKnown(id, extraDays: stableSpread(id, days: 30)) }
    }

    func stableSpread(_ id: String, days: Int) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(h % UInt64(days))
    }

    // MARK: - “继续”按钮

    public enum ContinueKind: Sendable, Equatable {
        case review(Int), kana, lesson(String), dialogue(String), practice, placement
    }

    public struct ContinuePlan: Sendable, Equatable {
        public var kind: ContinueKind
        public var title: String
        public var detail: String
        public var minutes: Int
    }

    /// 首页“继续”：顺序是到期复习、弱项假名、新微课、陪练。
    public func continuePlan() -> ContinuePlan {
        if !settings.placementDone {
            return ContinuePlan(kind: .placement, title: "先做定位测试", detail: "约 5 分钟，决定从哪里开始", minutes: 5)
        }
        let due = min(dueCount, max(reviewBudgetToday, 0))
        if due > 0 {
            let n = min(due, 20)
            return ContinuePlan(kind: .review(n), title: "复习 \(n) 张", detail: "约 \(max(1, n * 15 / 60)) 分钟", minutes: max(1, n * 15 / 60))
        }
        if !kanaProgress.passed && (!nextNewKana().isEmpty || !weakKana(limit: 1).isEmpty) {
            let p = kanaProgress
            return ContinuePlan(kind: .kana, title: "假名练习", detail: "已达标 \(p.mastered)/\(p.total) · 约 3 分钟", minutes: 3)
        }
        if let node = currentNode, newLessonBlockReason == nil {
            switch node {
            case .lesson(_, let l):
                return ContinuePlan(kind: .lesson(l), title: "新微课：\(index.lessons[l]?.title ?? "")", detail: "约 5 分钟 · 12 题", minutes: 5)
            case .dialogue(let u, _):
                return ContinuePlan(kind: .dialogue(u), title: "对话验收：\(index.unitById[u]?.dialogue?.title ?? "")", detail: "约 3 分钟", minutes: 3)
            }
        }
        return ContinuePlan(kind: .practice, title: "陪练或听力", detail: newLessonBlockReason ?? "约 5 分钟", minutes: 5)
    }
}

/// AI 建议要先过的硬规则（方案第八节）。
public enum HardRules {
    public static func clampNewPerDay(_ n: Int) -> Int { min(max(n, 3), 12) }

    /// 按上周复习正确率和是否按时，算下周每天的新句子数。
    public static func adjustNewPerDay(current: Int, reviewAccuracy: Double, onTime: Bool) -> Int {
        if reviewAccuracy < 0.8 { return clampNewPerDay(current / 2) }
        if reviewAccuracy > 0.92 && onTime { return clampNewPerDay(Int((Double(current) * 1.2).rounded(.up))) }
        return clampNewPerDay(current)
    }
}
