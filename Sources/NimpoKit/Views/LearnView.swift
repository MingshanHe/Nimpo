import SwiftUI
import NimpoCore

/// 学习页（首页）：连续天数和今日目标、“继续”、学习路径、假名支线。
public struct LearnView: View {
    let model: AppModel
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let _ = model.version
        let l = model.learner
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !model.settings.placementDone {
                    PlacementIntro(model: model)
                } else {
                    TopStatus(model: model)
                    Banners(model: model)
                    ContinueCard(model: model)
                    HStack(spacing: 10) {
                        Button { model.start(l.makeFlash()) } label: { Label("只有 1 分钟", systemImage: "bolt") }
                            .buttonStyle(SecondaryButtonStyle())
                        Button { model.startTenMinutes() } label: { Label("有 10 分钟", systemImage: "timer") }
                            .buttonStyle(SecondaryButtonStyle())
                        Spacer()
                    }
                    KanaBranchCard(model: model)
                    PathView(model: model)
                }
            }
            .padding(20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }
}

struct TopStatus: View {
    let model: AppModel
    var body: some View {
        let l = model.learner
        let st = l.streak()
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date.now.formatted(.dateTime.month().day().weekday(.wide).locale(Locale(identifier: "zh_CN"))))
                    .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill").foregroundStyle(st.days > 0 ? Theme.vermilion : Theme.ink3)
                    Text("连续 \(st.days) 天").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.ink)
                }
                if st.flexUsedThisWeek {
                    Text("本周的机动日已用，连续记录没断").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("今日目标").font(.system(size: 12)).foregroundStyle(Theme.ink2)
                Text("\(l.todayUnits) / \(model.settings.dailyGoal) 个单元").font(.system(size: 13, weight: .medium))
            }
            GoalRing(value: l.todayUnits, goal: model.settings.dailyGoal)
        }
    }
}

struct Banners: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 8) {
            if let e = model.loadError {
                banner(e, icon: "exclamationmark.triangle.fill", color: Theme.vermilion)
            }
            if let exp = model.signingExpiry {
                let days = Int(exp.timeIntervalSinceNow / 86400)
                if days <= 2 {
                    banner(days < 0 ? "签名已过期，请重新安装（学习记录不会丢）" : "签名还剩 \(max(days, 0)) 天到期，记得用电脑重新安装",
                           icon: "clock.badge.exclamationmark", color: Theme.amber)
                }
            }
            if model.needsBackupReminder {
                banner(model.accountsAvailable ? "超过 7 天没有备份。登录账号可以自动同步，或在设置里导出一份。" : "超过 7 天没有备份。可以在 设置 → 数据 里导出一份。",
                       icon: "externaldrive.badge.exclamationmark", color: Theme.amber)
            }
            if case .failed(let m) = model.syncState {
                banner("同步没成功：\(m)", icon: "icloud.slash", color: Theme.amber)
            }
        }
    }

    func banner(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 13)).foregroundStyle(color)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.08)))
    }
}

struct ContinueCard: View {
    let model: AppModel
    var body: some View {
        let plan = model.learner.continuePlan()
        VStack(alignment: .leading, spacing: 10) {
            Text("接下来").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
            Text(plan.title).font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
            Text(plan.detail).font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.85))
            Button { model.startContinue() } label: {
                HStack { Text("继续"); KeyCap(text: "↩") }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.vermilion)
                    .padding(.vertical, 10).padding(.horizontal, 26)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(.plain)
            .macShortcut(.return)
            .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.vermilion))
    }
}

struct KanaBranchCard: View {
    let model: AppModel
    var body: some View {
        let l = model.learner
        let p = l.kanaProgress
        HStack(spacing: 14) {
            Text("あ").font(.jp(26, .bold)).foregroundStyle(Theme.indigo)
                .frame(width: 46, height: 46).background(Circle().fill(Theme.indigo.opacity(0.1)))
            VStack(alignment: .leading, spacing: 3) {
                Text("假名支线").font(.system(size: 15, weight: .semibold))
                Text(p.passed ? "清音和浊音全部达标，偶尔抽查" : "清音和浊音 \(p.mastered) / \(p.total) 熟练（1.5 秒内答对）")
                    .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                let weak = l.weakKana(limit: 6)
                if !weak.isEmpty {
                    Text("最弱的几个：" + weak.map(\.char).joined(separator: " ")).font(.jp(13)).foregroundStyle(Theme.ink3)
                }
            }
            Spacer()
            Button("练假名") { model.start(l.makeKanaPractice()) }.buttonStyle(SecondaryButtonStyle())
        }
        .card()
    }
}

/// 学习路径：阶段 → 单元 → 微课节点和对话验收。
struct PathView: View {
    let model: AppModel
    var body: some View {
        let l = model.learner
        VStack(alignment: .leading, spacing: 16) {
            ForEach(model.index.course.stages, id: \.id) { stage in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("阶段 \(stage.id) · \(stage.title)").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.ink)
                        Spacer()
                    }
                    Text(stage.goal).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    ForEach(stage.units, id: \.id) { unit in
                        UnitCard(model: model, unit: unit, passed: l.passedUnits.contains(unit.id))
                    }
                }
            }
            HStack {
                Text("到期 \(l.dueCount) 张 · 已学 \(l.stats().learned) · 已毕业 \(l.stats().graduated)")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                Spacer()
            }
        }
    }
}

struct UnitCard: View {
    let model: AppModel
    let unit: NimpoCore.Unit
    let passed: Bool

    var body: some View {
        let l = model.learner
        let nodes = model.index.pathNodes.filter { $0.unitId == unit.id }
        let done = nodes.filter { l.status(of: $0) == .done }.count
        let isCurrentUnit = l.currentNode?.unitId == unit.id
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(unit.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(passed ? (l.skippedUnits.contains(unit.id) ? "已跳过（测试通过或定位起点之前）" : "已完成") : "\(done) / \(nodes.count)")
                        .font(.system(size: 12)).foregroundStyle(passed ? Theme.green : Theme.ink2)
                }
                Spacer()
                if !passed && !l.skippedUnits.contains(unit.id) {
                    Button("跳级测试") { model.start(l.makeSkipTest(unit.id)) }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.indigo)
                        .help("觉得已经会了？先测一下，通过就整个跳过")
                }
            }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(nodes, id: \.self) { node in
                    NodeButton(model: model, node: node, status: l.status(of: node))
                }
            }
            if isCurrentUnit && !passed {
                Text(unit.goal).font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
        }
        .card(padding: 14)
        .opacity(passed || isCurrentUnit || done > 0 ? 1 : 0.72)
    }
}

struct NodeButton: View {
    let model: AppModel
    let node: PathNodeRef
    let status: Learner.NodeStatus

    var title: String {
        switch node {
        case .lesson(_, let l): model.index.lessons[l]?.title ?? l
        case .dialogue(let u, _): "对话验收 · " + (model.index.unitById[u]?.dialogue?.title ?? "")
        }
    }

    var body: some View {
        Button { model.open(node) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title).font(.system(size: 13, weight: status == .current ? .semibold : .regular))
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(bg))
            .overlay(Capsule().stroke(status == .current ? Theme.vermilion : Theme.line))
        }
        .buttonStyle(.plain)
        .help(status == .done ? "重温（不影响排期）" : (status == .locked ? "先完成前面的节点" : "开始"))
    }

    var icon: String {
        switch status {
        case .done: "checkmark"
        case .current: if case .dialogue = node { "bubble.left.and.bubble.right.fill" } else { "play.fill" }
        case .locked: "lock.fill"
        }
    }
    var fg: Color { status == .current ? .white : (status == .done ? Theme.greenDark : Theme.ink3) }
    var bg: Color { status == .current ? Theme.vermilion : (status == .done ? Theme.okBg : Theme.card) }
}

/// 第一次打开：零基础直接开始，或做 5 分钟定位测试。
struct PlacementIntro: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("あ").font(.jp(44, .bold)).foregroundStyle(Theme.vermilion)
            Text("先定一个起点").font(.system(size: 26, weight: .bold))
            Text("做一个约 5 分钟的定位测试：假名、听辨、词汇、句子和助词。已经会的内容会直接跳过，不重复学。")
                .font(.system(size: 15)).foregroundStyle(Theme.ink2)
            Button { model.startPlacement() } label: { HStack { Text("做定位测试"); KeyCap(text: "↩") } }
                .buttonStyle(PrimaryButtonStyle()).macShortcut(.return)
            Button("我是零基础，直接从假名开始") { model.skipPlacement() }
                .buttonStyle(SecondaryButtonStyle())
            if model.auth == nil && model.accountsAvailable {
                Button("已经在另一台设备上学过？先登录同步") { model.showLogin = true }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.indigo)
            }
        }
        .card(padding: 24)
    }
}

struct PlacementResultView: View {
    let result: PlacementResult
    let model: AppModel
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("定位完成").font(.system(size: 28, weight: .bold))
                Text("你的水平：\(PlacementTest.levelTitles[min(result.level, 3)])").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.vermilion)
                let startTitle = model.index.unitById[result.startUnitId]?.title ?? ""
                let fromFirst = result.startUnitId == model.index.units.first?.id
                Text(fromFirst
                     ? "从「\(startTitle)」开始。假名在课里边学边练，也可以在练习页单独练。"
                     : "从「\(startTitle)」开始。之前的单元标为已会，30 天后抽查验证；觉得哪个单元还不熟，可以随时点开重温。")
                    .font(.system(size: 14)).foregroundStyle(Theme.ink2)
                VStack(spacing: 8) {
                    ForEach(PlacementTest.Module.allCases, id: \.self) { m in
                        if let s = result.scores[m.rawValue] {
                            HStack {
                                Text(m.title).font(.system(size: 14))
                                Spacer()
                                Text("\(Int(s * 100))%").font(.system(size: 14, weight: .semibold, design: .rounded))
                            }
                        }
                    }
                }.card()
                Button { close() } label: { HStack { Text("开始学习"); KeyCap(text: "↩") } }
                    .buttonStyle(PrimaryButtonStyle()).macShortcut(.return)
            }
            .padding(28).frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
    }
}
