import SwiftUI
import Charts
import NimpoCore

/// 记录页：最近 14 天、四项能力、易混点、AI 周报。
public struct StatsView: View {
    let model: AppModel
    @State var weeklyLoading = false
    @State var weeklyError: String?
    @State var latest: AITutor.WeeklyResult?

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let _ = model.version
        let s = model.learner.stats()
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    StatTile(value: "\(s.streak)", label: s.flexUsedThisWeek ? "连续天数（本周已用弹性日）" : "连续天数")
                    StatTile(value: "\(s.todayUnits)/\(s.dailyGoal)", label: "今天单元")
                    StatTile(value: s.accuracy7d.map { "\(Int($0 * 100))%" } ?? "—", label: "7 天正确率")
                    StatTile(value: "\(s.minutes7d)", label: "7 天分钟")
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle(text: "最近 14 天", sub: "每天完成的学习单元")
                    Chart {
                        ForEach(Array(s.unitsByDay.enumerated()), id: \.offset) { _, d in
                            BarMark(x: .value("日期", String(d.day.suffix(5))), y: .value("单元", d.units))
                                .foregroundStyle(d.units >= s.dailyGoal ? Theme.green : Theme.indigo.opacity(0.55))
                                .cornerRadius(3)
                        }
                        RuleMark(y: .value("目标", s.dailyGoal))
                            .foregroundStyle(Theme.vermilion.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 9)) } }
                    .frame(height: 160)
                }
                .card()

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: "四项能力", sub: "按最近的作答算")
                        ForEach(s.skills) { k in
                            HStack {
                                Text(k.skill.title).font(.system(size: 14, weight: .medium)).frame(width: 36, alignment: .leading)
                                ProgressBar(value: Double(k.level) / 4, color: Theme.indigo)
                                Text(k.accuracy.map { "\(Int($0 * 100))%" } ?? "—").font(.system(size: 12)).foregroundStyle(Theme.ink2).frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                    .card()
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(text: "容易混的", sub: "你选的 → 正确答案")
                        if s.confusions.isEmpty {
                            Text("还没有反复出错的地方").font(.system(size: 13)).foregroundStyle(Theme.ink3)
                        }
                        ForEach(Array(s.confusions.enumerated()), id: \.offset) { _, c in
                            HStack {
                                Text(c.chosen).font(.jp(14)).foregroundStyle(Theme.vermilion)
                                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.ink3)
                                Text(c.expected).font(.jp(14, .medium)).foregroundStyle(Theme.greenDark)
                                Spacer()
                                Text("\(c.count) 次").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                            }
                        }
                    }
                    .card()
                }

                HStack(spacing: 12) {
                    StatTile(value: "\(s.learned)", label: "在学")
                    StatTile(value: "\(s.graduated)", label: "已掌握")
                    StatTile(value: "\(s.known)", label: "标记会了")
                    StatTile(value: "\(s.dueNow)", label: "现在到期")
                    StatTile(value: "\(s.dueTomorrow)", label: "明天到期")
                }

                weeklySection
            }
            .padding(20)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }

    var reports: [WeeklyReport] {
        model.store.all(WeeklyReport.self).sorted { $0.createdAt > $1.createdAt }
    }

    @ViewBuilder var weeklySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(text: "每周分析", sub: "只发汇总数据给 AI；建议要过硬规则才会用")
                Button {
                    runWeekly()
                } label: {
                    if weeklyLoading { ProgressView().controlSize(.small) } else { Text("生成本周分析") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.tutor == nil || weeklyLoading || !model.settings.aiWeekly)
            }
            if model.tutor == nil {
                Text("需要在设置 → AI 里打开并填好密钥").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            if let weeklyError { Text(weeklyError).font(.system(size: 12)).foregroundStyle(Theme.vermilion) }
            if let r = reports.first {
                VStack(alignment: .leading, spacing: 8) {
                    Text(r.createdAt.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    Text(r.summary).font(.system(size: 14))
                    if !r.weaknesses.isEmpty {
                        Text("要补的").font(.system(size: 13, weight: .semibold))
                        ForEach(r.weaknesses, id: \.self) { Text("· \($0)").font(.system(size: 13)).foregroundStyle(Theme.ink2) }
                    }
                    if !r.suggestions.isEmpty {
                        Text("建议").font(.system(size: 13, weight: .semibold))
                        ForEach(r.suggestions, id: \.self) { Text("· \($0)").font(.system(size: 13)).foregroundStyle(Theme.ink2) }
                    }
                    if let n = r.appliedNewPerDay, n != model.settings.newSentencesPerDay, !r.applied {
                        HStack {
                            Text("每天新句子：\(model.settings.newSentencesPerDay) → \(n)").font(.system(size: 13, weight: .medium))
                            if let p = r.proposedNewPerDay, p != n {
                                Text("（AI 建议 \(p)，规则限制为 \(n)）").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                            }
                            Spacer()
                            Button("采用") { apply(r) }.buttonStyle(PrimaryButtonStyle()).frame(width: 96)
                        }
                    } else if r.applied {
                        Text("已采用：每天新句子 \(r.appliedNewPerDay ?? model.settings.newSentencesPerDay)").font(.system(size: 12)).foregroundStyle(Theme.greenDark)
                    }
                    if let latest, !latest.skipTestUnits.isEmpty {
                        Text("可以试试跳级测试").font(.system(size: 13, weight: .semibold))
                        ForEach(latest.skipTestUnits, id: \.self) { uid in
                            if let u = model.index.unitById[uid] {
                                Button("\(u.title) · 跳级测试") { model.start(model.learner.makeSkipTest(uid)) }
                                    .buttonStyle(.plain).foregroundStyle(Theme.indigo).font(.system(size: 13))
                            }
                        }
                    }
                }
                .card()
            }
        }
    }

    func runWeekly() {
        guard let tutor = model.tutor else { return }
        weeklyLoading = true; weeklyError = nil
        let l = model.learner
        let digest = l.weeklyDigest()
        let acc = (digest["review_accuracy"] as? Double) ?? 0
        var titles: [String: String] = [:]
        for u in model.index.units { titles[u.id] = u.title }
        Task { @MainActor in
            do {
                let w = try await tutor.weekly(digest: digest, currentNewPerDay: l.settings.newSentencesPerDay,
                                               reviewAccuracy: acc, onTime: l.reviewsOnTime, unitTitles: titles)
                let now = Date()
                let r = WeeklyReport(createdAt: now, updatedAt: now, summary: w.summary, weaknesses: w.weaknesses,
                                     suggestions: w.suggestions, proposedNewPerDay: w.proposedNewPerDay,
                                     appliedNewPerDay: w.allowedNewPerDay, applied: false)
                try model.store.put(r)
                latest = w
                model.refresh()
                model.scheduleSync(after: 2)
            } catch {
                weeklyError = error.localizedDescription
            }
            weeklyLoading = false
        }
    }

    func apply(_ r: WeeklyReport) {
        guard let n = r.appliedNewPerDay else { return }
        model.updateSettings { $0.newSentencesPerDay = HardRules.clampNewPerDay(n) }
        var r = r
        r.applied = true
        r.updatedAt = Date()
        try? model.store.put(r)
        model.refresh()
        model.flash("已采用：每天新句子 \(n)")
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }
}
