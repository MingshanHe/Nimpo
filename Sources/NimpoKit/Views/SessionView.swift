import SwiftUI
import NimpoCore

/// 答题页：微课、复习、闪练、假名、跳级测试、对话验收、定位测试共用。
public struct SessionView: View {
    @Bindable var c: SessionController
    let model: AppModel

    public init(controller: SessionController, model: AppModel) {
        self.c = controller
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            if c.isFinished {
                if let p = c.placementResult {
                    PlacementResultView(result: p, model: model) { c.close() }
                } else if let r = c.result {
                    DoneView(c: c, record: r, model: model)
                }
            } else if let q = c.question {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let n = c.notice {
                            Label(n, systemImage: "info.circle").font(.system(size: 13)).foregroundStyle(Theme.indigo)
                        }
                        Text(q.type.title.uppercased())
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink2)
                        QuestionBody(c: c, q: q, model: model)
                    }
                    .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 24)
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .id(q.id)
                BottomBar(c: c, q: q, model: model)
            }
        }
        .background(Theme.paper)
    }

    var header: some View {
        HStack(spacing: 12) {
            Button { c.quit() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink2)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .macShortcut(.escape)
            .help("退出（进度已保存）")
            ProgressBar(value: c.progress)
            Text(c.counter).font(.system(size: 13, design: .rounded)).foregroundStyle(Theme.ink2).monospacedDigit()
            Text(c.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }
}

/// 题目里要读的日语（找不到音频时用系统朗读）。
func spokenText(_ q: Question) -> String {
    if let t = q.answerTokens { return t.map(\.surface).joined() }
    if [.kanaIntro, .kanaReading].contains(q.type) { return q.prompt }
    if q.type == .listenKana { return q.answerText }
    return q.answerText
}

struct PlayButtons: View {
    let q: Question
    let model: AppModel
    var big = false
    @State var playing = false

    var body: some View {
        HStack(spacing: 12) {
            Button { play(slow: false) } label: {
                Label(big ? "播放" : "听", systemImage: "speaker.wave.2.fill")
                    .font(.system(size: big ? 18 : 15, weight: .semibold))
                    .padding(.horizontal, big ? 22 : 14).padding(.vertical, big ? 14 : 8)
                    .background(Capsule().fill(Theme.indigo))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .macShortcut(.space, enabled: q.type != .typeJa)
            if q.hasSlowAudio {
                Button { play(slow: true) } label: {
                    Label("慢速", systemImage: "tortoise.fill")
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().stroke(Theme.indigo))
                        .foregroundStyle(Theme.indigo)
                }
                .buttonStyle(.plain)
            }
            KeyCap(text: "空格")
        }
    }

    func play(slow: Bool) {
        model.audio.play(q.audio, slow: slow, hasSlow: q.hasSlowAudio, fallbackText: spokenText(q))
    }
}

/// 题干和作答区。
struct QuestionBody: View {
    @Bindable var c: SessionController
    let q: Question
    let model: AppModel
    @State var revealed = false

    var autoPlays: Bool {
        [.intro, .kanaIntro, .listenKana, .listenMeaning, .listenWord, .dictation, .speak].contains(q.type)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            prompt
            answerArea
        }
        .task(id: q.id) {
            revealed = false
            if autoPlays {
                try? await Task.sleep(nanoseconds: 250_000_000)
                model.audio.play(q.audio, hasSlow: q.hasSlowAudio, fallbackText: spokenText(q)) {
                    revealed = true
                }
            }
        }
    }

    // MARK: 题干

    @ViewBuilder var prompt: some View {
        if !q.context.isEmpty { ContextLines(lines: q.context, model: model) }
        switch q.type {
        case .intro:
            VStack(alignment: .leading, spacing: 14) {
                if let r = q.speakerRole { Text(r).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.vermilion) }
                PlayButtons(q: q, model: model, big: true)
                if revealed || c.feedback != nil {
                    FuriganaText(q.promptTokens ?? [], size: 28, showReading: model.settings.showFurigana)
                    if let t = q.translation { Text(t).font(.system(size: 17)).foregroundStyle(Theme.ink2) }
                    if !q.explanation.isEmpty {
                        Text(q.explanation.components(separatedBy: "\n").dropFirst().joined(separator: "\n"))
                            .font(.system(size: 14)).foregroundStyle(Theme.ink2)
                    }
                    SwapOptions(q: q, model: model)
                } else {
                    Button("先听，听完再看文字 · 点这里直接显示") { revealed = true }
                        .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink3)
                }
            }
        case .kanaIntro:
            VStack(alignment: .leading, spacing: 10) {
                Text(q.prompt).font(.jp(96, .medium)).foregroundStyle(Theme.ink)
                Text(q.answerText).font(.system(size: 22, weight: .medium, design: .rounded)).foregroundStyle(Theme.vermilion)
                Text(q.explanation).font(.system(size: 14)).foregroundStyle(Theme.ink2)
                PlayButtons(q: q, model: model)
            }
        case .kanaReading:
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(q.prompt).font(.jp(88, .medium)).foregroundStyle(Theme.ink)
                Spacer()
            }
        case .listenKana, .listenMeaning, .listenWord, .dictation:
            PlayButtons(q: q, model: model, big: true)
        case .wordMeaning:
            HStack {
                FuriganaText(q.promptTokens ?? [], size: 34, showReading: true)
                Spacer()
                Button { model.audio.play(q.audio, fallbackText: q.prompt) } label: {
                    Image(systemName: "speaker.wave.2").font(.system(size: 18)).foregroundStyle(Theme.indigo)
                }.buttonStyle(.plain).macShortcut(.space)
            }
        case .zhToJa, .order, .typeJa:
            Text(q.prompt).font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.ink)
            if q.type == .typeJa { Text("用假名或汉字输入都可以").font(.system(size: 13)).foregroundStyle(Theme.ink3) }
        case .particle:
            FuriganaText(q.promptTokens ?? [], size: 26, showReading: model.settings.showFurigana)
            if let t = q.translation { Text(t).font(.system(size: 15)).foregroundStyle(Theme.ink2) }
        case .dialogueFill:
            Text("轮到你说：").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.vermilion)
        case .match:
            Text("先点左边的日语，再点右边对应的意思").font(.system(size: 14)).foregroundStyle(Theme.ink2)
        case .speak:
            VStack(alignment: .leading, spacing: 10) {
                FuriganaText(q.promptTokens ?? [], size: 28, showReading: true)
                if let t = q.translation { Text(t).font(.system(size: 16)).foregroundStyle(Theme.ink2) }
                PlayButtons(q: q, model: model)
            }
        }
    }

    // MARK: 作答区

    @ViewBuilder var answerArea: some View {
        switch q.type {
        case .intro, .kanaIntro:
            EmptyView()
        case .order, .dictation:
            ChipBuilder(c: c, q: q)
        case .match:
            MatchView(c: c, q: q)
        case .typeJa:
            TypeAnswer(c: c, q: q)
        case .speak:
            SpeakAnswer(c: c, q: q, model: model)
        default:
            ChoiceList(c: c, q: q, model: model)
        }
    }
}

struct ContextLines: View {
    let lines: [DialogueLine]
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines, id: \.id) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text(line.isMine ? "我" : line.role)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(line.isMine ? Theme.vermilion : Theme.indigo)
                        .frame(width: 44, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        FuriganaText(line.tokens, size: 17, showReading: model.settings.showFurigana)
                        Text(line.zh).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    }
                    Spacer(minLength: 0)
                    Button { model.audio.play(line.id, slow: false, fallbackText: line.ja) } label: {
                        Image(systemName: "speaker.wave.1").foregroundStyle(Theme.ink3)
                    }.buttonStyle(.plain)
                }
            }
        }
        .card(padding: 12)
    }
}

/// 新句子下面的“换个词”：点一下听替换后的说法。
struct SwapOptions: View {
    let q: Question
    let model: AppModel
    var body: some View {
        if let id = q.cardId, let s = model.index.sentence(id), let sw = s.swap, !sw.options.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("换个词也能用：「\(s.tokens[sw.token].surface)」可以换成")
                    .font(.system(size: 13)).foregroundStyle(Theme.ink2)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Array(sw.options.enumerated()), id: \.offset) { i, o in
                        Button { model.audio.play("\(s.id)_swap\(i)", slow: false, fallbackText: o.ja) } label: {
                            VStack(spacing: 1) {
                                Text(o.ja).font(.jp(16))
                                Text(o.zh).font(.system(size: 11)).foregroundStyle(Theme.ink3)
                            }
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                }
            }
        }
    }
}

struct ChoiceList: View {
    @Bindable var c: SessionController
    let q: Question
    let model: AppModel

    var isJapanese: Bool { [.listenKana, .zhToJa, .particle, .dialogueFill].contains(q.type) }

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Array(q.choices.enumerated()), id: \.element.id) { i, ch in
                Button { c.choose(ch.id) } label: {
                    HStack(spacing: 12) {
                        KeyCap(text: "\(i + 1)")
                        if let t = ch.tokens {
                            FuriganaText(t, size: 19, showReading: model.settings.showFurigana)
                        } else {
                            Text(ch.text)
                                .font(isJapanese ? .jp(q.type == .listenKana ? 30 : 20) : .system(size: 17))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        mark(ch)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(background(ch)))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(border(ch), lineWidth: 1.2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(c.feedback != nil)
                .macShortcut(KeyEquivalent(Character("\(i + 1)")), enabled: i < 9 && c.feedback == nil)
            }
        }
    }

    func background(_ ch: Choice) -> Color {
        guard c.feedback != nil else { return Theme.card }
        if ch.id == q.answerId { return Theme.okBg }
        if ch.id == c.chosenId { return Theme.badBg }
        return Theme.card
    }

    func border(_ ch: Choice) -> Color {
        guard c.feedback != nil else { return Theme.line }
        if ch.id == q.answerId { return Theme.green }
        if ch.id == c.chosenId { return Theme.vermilion }
        return Theme.line
    }

    @ViewBuilder func mark(_ ch: Choice) -> some View {
        if c.feedback != nil {
            if ch.id == q.answerId { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) }
            else if ch.id == c.chosenId { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.vermilion) }
        }
    }
}

/// 排序和听写：点下面的块拼到上面，点上面的块拿掉。
struct ChipBuilder: View {
    @Bindable var c: SessionController
    let q: Question

    var remaining: [Choice] {
        var used = Set(c.picked.map(\.id))
        return q.chips.filter { ch in
            if used.contains(ch.id) { used.remove(ch.id); return false }
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlowLayout(spacing: 6, lineSpacing: 8) {
                ForEach(c.picked) { ch in
                    Button { c.picked.removeAll { $0.id == ch.id } } label: { chip(ch) }
                        .buttonStyle(ChipButtonStyle(selected: true))
                        .disabled(c.feedback != nil)
                }
            }
            .frame(minHeight: 52, alignment: .topLeading)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(remaining) { ch in
                    Button { c.picked.append(ch) } label: { chip(ch) }
                        .buttonStyle(ChipButtonStyle())
                        .disabled(c.feedback != nil)
                }
            }
            if q.type == .dictation {
                Text("听一句，点选假名块拼出来").font(.system(size: 13)).foregroundStyle(Theme.ink3)
            }
        }
    }

    func chip(_ ch: Choice) -> some View {
        VStack(spacing: 0) {
            if let sub = ch.sub { Text(sub).font(.jp(10)).foregroundStyle(Theme.ink3) }
            Text(ch.text).font(.jp(19)).foregroundStyle(Theme.ink)
        }
    }
}

struct MatchView: View {
    @Bindable var c: SessionController
    let q: Question
    @State var rightOrder: [MatchPair] = []

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 10) {
                ForEach(q.pairs) { p in
                    Button { c.tapMatch(left: p.id) } label: {
                        VStack(spacing: 0) {
                            if let s = p.leftSub { Text(s).font(.jp(11)).foregroundStyle(Theme.ink3) }
                            Text(p.left).font(.jp(19))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(MatchStyle(state: state(left: p.id)))
                    .disabled(c.matchDone.contains(p.id))
                }
            }
            VStack(spacing: 10) {
                ForEach(rightOrder) { p in
                    Button { c.tapMatch(right: p.id) } label: {
                        Text(p.right).font(.system(size: 16)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(MatchStyle(state: c.matchDone.contains(p.id) ? .done : (c.matchFlash == p.id ? .wrong : .idle)))
                    .disabled(c.matchDone.contains(p.id))
                }
            }
        }
        .onAppear { if rightOrder.isEmpty { rightOrder = q.pairs.shuffled() } }
    }

    func state(left id: String) -> MatchStyle.State {
        if c.matchDone.contains(id) { return .done }
        if c.matchLeft == id { return .selected }
        return .idle
    }
}

struct MatchStyle: ButtonStyle {
    enum State { case idle, selected, done, wrong }
    let state: State
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(state == .done ? Theme.ink3 : Theme.ink)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(stroke, lineWidth: state == .selected ? 1.8 : 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
    var fill: Color {
        switch state {
        case .idle: Theme.card
        case .selected: Theme.indigo.opacity(0.1)
        case .done: Theme.okBg
        case .wrong: Theme.badBg
        }
    }
    var stroke: Color {
        switch state {
        case .idle: Theme.line
        case .selected: Theme.indigo
        case .done: Theme.green.opacity(0.5)
        case .wrong: Theme.vermilion
        }
    }
}

struct TypeAnswer: View {
    @Bindable var c: SessionController
    let q: Question
    @FocusState var focused: Bool

    var body: some View {
        TextField("输入日语", text: $c.typed)
            .font(.jp(22))
            .textFieldStyle(.plain)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(focused ? Theme.indigo : Theme.line))
            .focused($focused)
            .disabled(c.feedback != nil)
            .onSubmit { if c.feedback == nil { c.checkTyped() } }
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .onAppear { focused = true }
    }
}

/// 开口题：点一下开始说，再点一下结束。
struct SpeakAnswer: View {
    @Bindable var c: SessionController
    let q: Question
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if c.feedback == nil {
                Button { toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: model.speech.state == .recording ? "stop.circle.fill" : "mic.circle.fill")
                            .font(.system(size: 30))
                        Text(label).font(.system(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22).padding(.vertical, 12)
                    .background(Capsule().fill(model.speech.state == .recording ? Theme.vermilion : Theme.indigo))
                }
                .buttonStyle(.plain)
                .disabled(model.speech.state == .processing)
                #if os(macOS)
                Text("Mac 上点一下开始、再点一下结束，不用一直按住").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                #endif
                if model.speech.state == .recording, !model.speech.transcript.isEmpty {
                    Text(model.speech.transcript).font(.jp(17)).foregroundStyle(Theme.ink2)
                }
                if let e = model.speech.lastError {
                    Text(e).font(.system(size: 13)).foregroundStyle(Theme.vermilion)
                }
                if let fb = c.speechFeedback {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("没听清，识别成了：").font(.system(size: 13)).foregroundStyle(Theme.ink2)
                        Text(c.speechHeard?.isEmpty == false ? c.speechHeard! : "（没有识别出内容）").font(.jp(18))
                        if let s = fb.similarity { Text("和目标读音相似 \(Int(s * 100))%，80% 算通过").font(.system(size: 12)).foregroundStyle(Theme.ink3) }
                        HStack {
                            Button("再说一次") { toggle() }.buttonStyle(SecondaryButtonStyle())
                            Button("我说对了") { c.manualSpeechPass() }.buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.badBg))
                }
                Button("现在不方便出声，换成听选题") { model.speech.cancel(); c.skipSpeaking() }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.ink2)
            }
        }
    }

    var label: String {
        switch model.speech.state {
        case .idle: c.speechFeedback == nil ? "点一下开始说" : "再说一次"
        case .recording: "说完点这里"
        case .processing: "识别中…"
        }
    }

    func toggle() {
        Task { @MainActor in
            switch model.speech.state {
            case .idle:
                model.audio.stop()
                await model.speech.start(hint: q.answerText)
            case .recording:
                let text = await model.speech.stop()
                c.speechResult(text)
            case .processing:
                break
            }
        }
    }
}

/// 底部：检查按钮或答题反馈。
struct BottomBar: View {
    @Bindable var c: SessionController
    let q: Question
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.line)
            Group {
                if let fb = c.feedback, q.type.isScored {
                    FeedbackPanel(c: c, q: q, fb: fb, model: model)
                } else {
                    actionRow
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(c.feedback.map { $0.correct ? Theme.okBg : Theme.badBg } ?? Theme.paper)
    }

    @ViewBuilder var actionRow: some View {
        switch q.type {
        case .intro, .kanaIntro:
            continueButton("继续")
        case .order, .dictation:
            Button { c.checkSequence() } label: { HStack { Text("检查"); KeyCap(text: "↩") } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(c.picked.count != q.answerSequence.count)
                .macShortcut(.return, enabled: c.picked.count == q.answerSequence.count)
        case .typeJa:
            Button { c.checkTyped() } label: { Text("检查") }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(c.typed.trimmingCharacters(in: .whitespaces).isEmpty)
        default:
            #if os(macOS)
            Text("键盘：1–4 选择 · 空格 重听 · ↩ 检查和继续 · Esc 退出（进度已保存）")
                .font(.system(size: 12)).foregroundStyle(Theme.ink3)
            #else
            EmptyView()
            #endif
        }
    }

    func continueButton(_ title: String) -> some View {
        Button { c.next() } label: { HStack { Text(title); KeyCap(text: "↩") } }
            .buttonStyle(PrimaryButtonStyle())
            .macShortcut(.return)
    }
}

struct FeedbackPanel: View {
    @Bindable var c: SessionController
    let q: Question
    let fb: Feedback
    let model: AppModel

    var testMode: Bool { c.placement != nil || c.kind == .skipTest }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: fb.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 22)).foregroundStyle(fb.correct ? Theme.green : Theme.vermilion)
                Text(fb.correct ? "答对了" : "正确答案是")
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(fb.correct ? Theme.greenDark : Theme.vermilion)
                Spacer()
                if q.audio != nil {
                    Button { model.audio.play(q.audio, slow: false, hasSlow: q.hasSlowAudio, fallbackText: spokenText(q)) } label: {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.indigo)
                    }.buttonStyle(.plain)
                }
            }
            if let t = q.answerTokens {
                FuriganaText(t, size: 20, showReading: true)
            } else {
                Text(fb.expected).font(.jp(20)).foregroundStyle(Theme.ink)
            }
            if let tr = q.translation, q.type != .listenMeaning || !fb.correct {
                Text(tr).font(.system(size: 14)).foregroundStyle(Theme.ink2)
            }
            if !fb.correct, let chosen = fb.chosenText, !chosen.isEmpty, q.type != .match {
                Text("你的答案：\(chosen)").font(.system(size: 13)).foregroundStyle(Theme.ink2)
            }
            if !fb.correct && !q.explanation.isEmpty && !testMode {
                Text(q.explanation).font(.system(size: 13)).foregroundStyle(Theme.ink2).lineLimit(6)
            }
            if let ai = c.aiText {
                Text(ai).font(.system(size: 14)).foregroundStyle(Theme.ink)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.7)))
            }
            HStack(spacing: 8) {
                if !testMode && q.cardId != nil {
                    if fb.correct {
                        Button(c.markedKnown ? "30 天后再验证" : "已经会了") { c.markKnown() }
                            .buttonStyle(SecondaryButtonStyle()).disabled(c.markedKnown)
                    }
                    if !fb.correct && model.tutor != nil && model.settings.aiExplain {
                        Button { c.askWhy() } label: {
                            if c.aiLoading { ProgressView().controlSize(.small) } else { Text("为什么？") }
                        }
                        .buttonStyle(SecondaryButtonStyle()).disabled(c.aiText != nil || c.aiLoading)
                    }
                    Menu {
                        Button(c.flagged ? "已标记，暂停这张卡" : "这句有问题（暂停这张卡）") { c.flag() }.disabled(c.flagged)
                    } label: { Image(systemName: "ellipsis.circle").foregroundStyle(Theme.ink2) }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #endif
                    .help("这句有问题")
                }
                Spacer()
                Button { c.next() } label: { HStack { Text("继续"); KeyCap(text: "↩") } }
                    .buttonStyle(PrimaryButtonStyle(color: fb.correct ? Theme.green : Theme.vermilion))
                    .frame(maxWidth: 200)
                    .macShortcut(.return)
            }
        }
    }
}

/// 完成页：用时、正确率、今天的目标、明天复习什么。
struct DoneView: View {
    let c: SessionController
    let record: StudySession
    let model: AppModel

    var body: some View {
        let l = model.learner
        let today = l.todayUnits, goal = model.settings.dailyGoal
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title).font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.ink)
                Text(goalLine(today: today, goal: goal)).font(.system(size: 15)).foregroundStyle(Theme.ink2)
                HStack(spacing: 14) {
                    stat(timeString(record.seconds), "用时")
                    if record.questions > 0 { stat("\(record.correct)/\(record.questions)", "答对") }
                    stat("\(today)/\(goal)", "今日单元")
                    stat("\(l.streak().days) 天", "连续")
                }
                if !c.runner.wrong.isEmpty && c.kind.requeueNote {
                    Text("答错的 \(c.runner.wrong.count) 题已在本节末尾重出，也会更早进入复习。").font(.system(size: 13)).foregroundStyle(Theme.ink2)
                }
                Text(c.tomorrowLine).font(.system(size: 14)).foregroundStyle(Theme.ink2)
                if today >= goal {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("今日小结").font(.system(size: 15, weight: .semibold))
                        ForEach(l.dailySummary(), id: \.self) { Text($0).font(.system(size: 14)).foregroundStyle(Theme.ink2) }
                    }.card()
                }
                if model.auth != nil {
                    Text(syncLine).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                VStack(spacing: 10) {
                    if model.tenMinutesLeft {
                        Button { c.close(); model.startContinue() } label: { HStack { Text("继续下一项"); KeyCap(text: "↩") } }
                            .buttonStyle(PrimaryButtonStyle()).macShortcut(.return)
                        Button("先到这里") { model.tenMinuteMode = false; c.close() }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button { c.close() } label: { HStack { Text("回到学习路径"); KeyCap(text: "↩") } }
                            .buttonStyle(PrimaryButtonStyle()).macShortcut(.return)
                        Button("再来 1 分钟闪练") { c.close(); model.start(model.learner.makeFlash()) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    var title: String {
        switch record.passed {
        case true?: return c.kind == .skipTest ? "通过了，这个单元已跳过" : "验收通过"
        case false?: return c.kind == .skipTest ? "这次没通过，按顺序学会更稳" : "差一点，再练练这个单元"
        default: return "这一节完成了"
        }
    }

    func goalLine(today: Int, goal: Int) -> String {
        if today >= goal { return "今天的目标完成了。" }
        return "今天的目标还差 \(goal - today) 个单元，连续记录已经保住。"
    }

    var syncLine: String {
        switch model.syncState {
        case .syncing: "正在同步到另一台设备…"
        case .ok: "已同步，另一台设备上也能看到"
        case .failed(let m): "同步没成功：\(m)。下次打开会再试"
        case .idle: "学完会自动同步"
        }
    }

    func stat(_ v: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(Theme.ink)
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.ink2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
    }
}

func timeString(_ s: Double) -> String {
    let m = Int(s) / 60, sec = Int(s) % 60
    return m > 0 ? "\(m) 分 \(sec) 秒" : "\(sec) 秒"
}

extension SessionKind {
    var requeueNote: Bool { ![.skipTest, .placement, .dialogue].contains(self) }
}
