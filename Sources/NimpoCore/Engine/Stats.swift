import Foundation

/// 记录页和首页用的统计：每天学了多少、连续天数、四项能力、混淆对、每日小结。
public struct StatsSnapshot: Sendable {
    public var todayUnits: Int
    public var dailyGoal: Int
    public var streak: Int
    public var flexUsedThisWeek: Bool
    public var unitsByDay: [(day: String, units: Int)]   // 最近 14 天，旧到新
    public var learned: Int
    public var graduated: Int
    public var known: Int
    public var dueNow: Int
    public var dueTomorrow: Int
    public var skills: [SkillLevel]
    public var confusions: [(expected: String, chosen: String, count: Int)]
    public var accuracy7d: Double?
    public var minutes7d: Int
}

public struct SkillLevel: Sendable, Identifiable {
    public var skill: Skill
    public var accuracy: Double?
    public var answered: Int
    public var level: Int     // 0...4
    public var id: String { skill.rawValue }
}

extension Learner {
    /// 每个学完的单元算 1 个；中途退出的不算。
    public func unitsByDay() -> [String: Int] {
        var out: [String: Int] = [:]
        for s in sessions where s.completed && s.kind != .placement {
            out[clock.dayKey(s.startedAt), default: 0] += 1
        }
        return out
    }

    public var todayUnits: Int { unitsByDay()[clock.dayKey(now())] ?? 0 }

    /// 连续天数：每周一天机动日不断记录（不能连着两天没学）；今天还没学不算断。
    public func streak() -> (days: Int, flexUsedThisWeek: Bool) {
        let byDay = unitsByDay()
        guard let firstKey = byDay.keys.min() else { return (0, false) }
        var day = now()
        if byDay[clock.dayKey(day)] == nil { day = clock.addDays(-1, to: day) }
        var count = 0
        var flexWeeks = Set<String>()
        var thisWeekFlex = false
        var lastWasGap = false
        let thisWeek = clock.weekKey(now())
        while clock.dayKey(day) >= firstKey {
            if (byDay[clock.dayKey(day)] ?? 0) > 0 {
                count += 1
                lastWasGap = false
            } else {
                let w = clock.weekKey(day)
                if lastWasGap || flexWeeks.contains(w) { break }
                flexWeeks.insert(w)
                if w == thisWeek { thisWeekFlex = true }
                lastWasGap = true
            }
            day = clock.addDays(-1, to: day)
        }
        return (count, thisWeekFlex)
    }

    public func skillLevels(window: Int = 300) -> [SkillLevel] {
        let since = clock.addDays(-60, to: now())
        let recent = logs(since: since).sorted { $0.at > $1.at }
        return Skill.allCases.map { skill in
            let ls = recent.filter { QuestionType(rawValue: $0.questionType)?.skill == skill }.prefix(window)
            let acc = ls.isEmpty ? nil : Double(ls.filter(\.correct).count) / Double(ls.count)
            // 等级：答题量和正确率一起决定，0 = 还没练
            var level = 0
            if let acc, ls.count >= 5 {
                level = acc >= 0.9 ? 4 : acc >= 0.8 ? 3 : acc >= 0.65 ? 2 : 1
                if ls.count < 30 { level = min(level, 2) }
            }
            return SkillLevel(skill: skill, accuracy: acc, answered: ls.count, level: level)
        }
    }

    /// 假名听辨的混淆对：听到 A 选了 B。
    public func confusions(limit: Int = 5) -> [(expected: String, chosen: String, count: Int)] {
        var counts: [String: Int] = [:]
        for l in logs(since: clock.addDays(-60, to: now())) where !l.correct && l.questionType == QuestionType.listenKana.rawValue {
            if let e = l.expected, let c = l.chosen { counts["\(e)|\(c)", default: 0] += 1 }
        }
        return counts.sorted { $0.value > $1.value }.prefix(limit).map {
            let p = $0.key.split(separator: "|").map(String.init)
            return (p[0], p.count > 1 ? p[1] : "", $0.value)
        }
    }

    public func stats() -> StatsSnapshot {
        let byDay = unitsByDay()
        var days: [(String, Int)] = []
        for i in stride(from: 13, through: 0, by: -1) {
            let k = clock.dayKey(clock.addDays(-i, to: now()))
            days.append((k, byDay[k] ?? 0))
        }
        let st = streak()
        let weekLogs = logs(since: clock.addDays(-7, to: now()))
        let acc = weekLogs.isEmpty ? nil : Double(weekLogs.filter(\.correct).count) / Double(weekLogs.count)
        let weekSessions = sessions.filter { $0.startedAt >= clock.addDays(-7, to: now()) }
        let minutes = Int(weekSessions.reduce(0) { $0 + min($1.seconds, 1800) } / 60)
        let tomorrowEnd = clock.endOfDay(clock.addDays(1, to: now()))
        return StatsSnapshot(
            todayUnits: byDay[clock.dayKey(now())] ?? 0,
            dailyGoal: settings.dailyGoal,
            streak: st.days, flexUsedThisWeek: st.flexUsedThisWeek,
            unitsByDay: days.map { (day: $0.0, units: $0.1) },
            learned: cards.values.filter { $0.reps > 0 && $0.kind != .kana && $0.status != .known }.count,
            graduated: cards.values.filter { $0.status == .graduated }.count,
            known: cards.values.filter { $0.status == .known }.count,
            dueNow: dueCount,
            dueTomorrow: dueCards(at: tomorrowEnd).count,
            skills: skillLevels(),
            confusions: confusions(),
            accuracy7d: acc,
            minutes7d: minutes)
    }

    /// 每日小结三行：进步最大的一点、最需要补的一点、明天的三个任务。不开 AI 时由程序生成。
    public func dailySummary() -> [String] {
        let today = logs(since: clock.startOfDay(now()))
        var best = "今天开始了，明天接着来。"
        var worst = "没有明显的弱项。"
        if !today.isEmpty {
            var bySkill: [Skill: (Int, Int)] = [:]
            for l in today {
                guard let s = QuestionType(rawValue: l.questionType)?.skill else { continue }
                var v = bySkill[s] ?? (0, 0); v.0 += l.correct ? 1 : 0; v.1 += 1; bySkill[s] = v
            }
            let ranked = bySkill.filter { $0.value.1 >= 2 }.map { ($0.key, Double($0.value.0) / Double($0.value.1), $0.value.1) }
                .sorted { $0.1 > $1.1 }
            let newCount = cards.values.filter { ($0.introducedAt ?? .distantPast) >= clock.startOfDay(now()) && $0.kind != .kana }.count
            if newCount > 0 {
                best = "新学了 \(newCount) 个句子和词。"
            } else if let top = ranked.first {
                best = "\(top.0.title)最稳：正确率 \(Int(top.1 * 100))%。"
            }
            if let low = ranked.last, low.1 < 0.85 {
                worst = "\(low.0.title)要补：今天正确率 \(Int(low.1 * 100))%。"
            }
            let missed = Dictionary(grouping: today.filter { !$0.correct }, by: \.cardId).max { $0.value.count < $1.value.count }
            if let m = missed, m.value.count >= 2, let item = index.items[m.key] {
                worst = "「\(item.ja)」错了 \(m.value.count) 次，明天会再出现。"
            }
        }
        var tasks: [String] = []
        let tomorrow = clock.endOfDay(clock.addDays(1, to: now()))
        let due = dueCards(at: tomorrow).count
        if due > 0 { tasks.append("复习 \(min(due, Learner.maxReviewsPerDay)) 张") }
        if !kanaProgress.passed { tasks.append("假名练习") }
        if let node = currentNode {
            switch node {
            case .lesson(_, let l): tasks.append("新课「\(index.lessons[l]?.title ?? "")」")
            case .dialogue(let u, _): tasks.append("对话验收「\(index.unitById[u]?.title ?? "")」")
            }
        }
        if tasks.count < 3 { tasks.append("听力 5 分钟") }
        return ["进步：\(best)", "要补：\(worst)", "明天：" + tasks.prefix(3).joined(separator: "、")]
    }

    /// 提醒时间：最近 30 天最常学习的两个时段；数据不够用默认值。
    public func suggestedReminderHours() -> [Int] {
        let recent = sessions.filter { $0.startedAt >= clock.addDays(-30, to: now()) && $0.completed }
        guard recent.count >= 6 else { return settings.reminderHours }
        var counts: [Int: Int] = [:]
        for s in recent { counts[clock.hour(s.startedAt), default: 0] += 1 }
        let top = counts.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.map(\.key)
        var picked: [Int] = []
        for h in top where picked.allSatisfy({ abs($0 - h) >= 3 }) && picked.count < 2 { picked.append(h) }
        if picked.count < 2 { return settings.reminderHours }
        return picked.sorted()
    }

    /// 每周分析发给 AI 的数据：只有汇总，没有原始记录。
    public func weeklyDigest() -> [String: Any] {
        let since = clock.addDays(-7, to: now())
        let ls = logs(since: since)
        let reviews = ls.filter { $0.grade > 0 }
        let acc = reviews.isEmpty ? 0 : Double(reviews.filter(\.correct).count) / Double(reviews.count)
        var byType: [String: [String: Int]] = [:]
        for l in ls {
            var v = byType[l.questionType] ?? ["answered": 0, "correct": 0]
            v["answered"]! += 1; if l.correct { v["correct"]! += 1 }
            byType[l.questionType] = v
        }
        let missed = Dictionary(grouping: ls.filter { !$0.correct }, by: \.cardId)
            .sorted { $0.value.count > $1.value.count }.prefix(10)
            .compactMap { kv -> [String: Any]? in
                guard let item = index.items[kv.key] else { return nil }
                return ["ja": item.ja, "zh": item.zh, "wrong": kv.value.count]
            }
        let st = stats()
        return [
            "days_studied": st.unitsByDay.suffix(7).filter { $0.units > 0 }.count,
            "units_last_7_days": st.unitsByDay.suffix(7).map(\.units),
            "daily_goal": settings.dailyGoal,
            "streak": st.streak,
            "review_accuracy": (acc * 100).rounded() / 100,
            "answers": ls.count,
            "by_question_type": byType,
            "most_missed": missed,
            "due_now": st.dueNow,
            "learned_items": st.learned,
            "graduated_items": st.graduated,
            "current_unit": currentUnit?.title ?? "全部学完",
            "current_stage": currentStage,
            "new_sentences_per_day": settings.newSentencesPerDay,
            "kana_mastered": "\(kanaProgress.mastered)/\(kanaProgress.total)",
            "skills": Dictionary(uniqueKeysWithValues: st.skills.map { ($0.skill.rawValue, $0.accuracy.map { ($0 * 100).rounded() / 100 } ?? -1) }),
        ]
    }

    /// 上周复习是否按时：到期卡在 7 天里有没有积压到 60 张以上。
    public var reviewsOnTime: Bool { dueCount <= 20 }
}
