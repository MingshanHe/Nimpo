import Foundation

/// 演示用的学习记录：模拟最近两周每天学一会儿，让首页、记录、复习都有内容。
/// 只给 App Store 截图用（启动参数 -NimpoDemo，见 AppModel.demo）：记录存在内存里，不碰真实数据。
public enum DemoData {
    /// 从 days 天前开始，每天早上：有到期的先复习，前两天练假名，再学 1–2 节新课；大约每 7 道计分题答错一道。
    /// skip 里的那几天没学（演示「机动日」：每周可以空一天，连续天数不断）。
    public static func seed(_ L: Learner, days: Int = 14, skip: Set<Int> = [4], now: Date = Date()) {
        let realNow = L.now
        defer { L.now = realNow; L.reload() }
        let cal = Calendar.current
        let first = cal.date(byAdding: .day, value: -days, to: now) ?? now
        let start = cal.date(bySettingHour: 8, minute: 40, second: 0, of: first) ?? first
        let clock = Clock(start)
        L.now = { clock.t }
        PlacementTest(learner: L).finish(zeroBased: true)
        var scored = 0
        for d in 0...days {
            clock.t = start.addingTimeInterval(Double(d) * 86400)
            if skip.contains(d) { continue }
            if d == days {
                // 今天：只复习一组；停在单元末尾的对话上时把对话做完，留着「接下来」的新课给截图
                if case .dialogue(let u, _)? = L.currentNode { play(L.makeDialogue(u), L, &scored, clock) }
                if !L.dueCards().isEmpty { play(L.makeReview(limit: 8), L, &scored, clock) }
                break
            }
            if !L.dueCards().isEmpty { play(L.makeReview(), L, &scored, clock) }
            if d < 2 { play(L.makeKanaPractice(), L, &scored, clock) }
            for _ in 0..<(d % 3 == 0 ? 2 : 1) {
                switch L.currentNode {
                case .lesson(_, let id)?: play(L.makeLesson(id), L, &scored, clock)
                case .dialogue(let u, _)?: play(L.makeDialogue(u), L, &scored, clock)
                case nil: break
                }
            }
        }
    }

    /// 模拟的时间（Learner.now 读它；用类是为了边答题边往前走）
    final class Clock: @unchecked Sendable {
        var t: Date
        init(_ t: Date) { self.t = t }
    }

    /// 把一节做完：大多答对，偶尔答错（答错的题会在这一节里重出，再答对）。
    static func play(_ r: SessionRunner?, _ L: Learner, _ scored: inout Int, _ clock: Clock) {
        guard let r else { return }
        var guardCount = 0
        while let q = r.current, guardCount < 400 {
            guardCount += 1
            var resp = answer(q)
            if q.type.isScored {
                scored += 1
                if scored % 7 == 0 { resp = wrongAnswer(q) ?? resp }
            }
            clock.t = clock.t.addingTimeInterval(9)
            _ = r.submit(resp, ms: 4200)
            r.advance()
        }
        _ = L.finish(r)
        clock.t = clock.t.addingTimeInterval(120)
    }

    /// 某道题的正确作答。
    public static func answer(_ q: Question) -> Response {
        if !q.type.isScored { return .seen }
        if q.type == .match { return .match(wrong: []) }
        if q.type == .speak { return .speech(recognized: q.speechTarget ?? "", manualPass: false) }
        if !q.answerSequence.isEmpty { return .sequence(q.answerSequence) }
        if let a = q.answerId { return .choice(a) }
        if let a = q.accepted.first { return .text(a) }
        return .seen
    }

    static func wrongAnswer(_ q: Question) -> Response? {
        if let a = q.answerId, let other = q.choices.first(where: { $0.id != a }) { return .choice(other.id) }
        if q.answerSequence.count > 1 { return .sequence(q.answerSequence.reversed()) }
        return nil
    }

    /// 截图时停在某种题上：把前面的题答对跳过去，直到出现 type 这种题（没有就停在最后一题前）。
    public static func skip(_ r: SessionRunner, to type: QuestionType) {
        var guardCount = 0
        while let q = r.current, q.type != type, guardCount < 400, r.position + 1 < r.queue.count {
            guardCount += 1
            _ = r.submit(answer(q), ms: 3000)
            r.advance()
        }
    }
}
