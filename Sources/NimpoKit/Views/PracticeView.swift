import SwiftUI
import NimpoCore

/// 练习页：假名表、听力模式、情景陪练、随手记。
public struct PracticeView: View {
    let model: AppModel
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        let _ = model.version
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    PracticeTile(title: "听力模式", sub: "连播学过的句子，每句后留跟读停顿", icon: "headphones") {
                        model.listening = ListeningController(model: model)
                    }
                    PracticeTile(title: "情景陪练", sub: model.tutor == nil ? "需要在设置里打开 AI" : "AI 扮对方，只用你学过的词",
                                 icon: "bubble.left.and.bubble.right") {
                        model.route = .practice
                        showScenes = true
                    }
                }
                if showScenes { ScenePicker(model: model) { showScenes = false } }
                NotesSection(model: model)
                KanaTable(model: model)
            }
            .padding(20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.paper)
    }

    @State private var showScenes = false
}

struct PracticeTile: View {
    let title: String
    let sub: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 22)).foregroundStyle(Theme.vermilion)
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.ink2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .card(padding: 14)
        }
        .buttonStyle(.plain)
    }
}

struct ScenePicker: View {
    let model: AppModel
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(text: "选一个场景", sub: model.tutor == nil ? "先在设置 → AI 里打开并填好密钥" : "结束后给纠错，纠错可以一键做成卡片")
                Button("收起", action: close).buttonStyle(.plain).foregroundStyle(Theme.ink2)
            }
            ForEach(ChatController.scenes(model.index)) { s in
                Button {
                    model.chat = ChatController(model: model, scene: s)
                    close()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.ink)
                            Text("对方：\(s.role) · \(s.goal)").font(.system(size: 12)).foregroundStyle(Theme.ink2).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.ink3)
                    }
                    .card(padding: 12)
                }
                .buttonStyle(.plain)
                .disabled(model.tutor == nil)
            }
        }
    }
}

/// 假名表：点任意假名听读音；颜色表示熟练度。
struct KanaTable: View {
    let model: AppModel
    @State var script = "hiragana"

    var body: some View {
        let l = model.learner
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: "假名表", sub: "点任意假名可以听读音")
                Picker("", selection: $script) {
                    Text("平假名").tag("hiragana")
                    Text("片假名").tag("katakana")
                }
                .pickerStyle(.segmented).frame(width: 180)
            }
            let ks = model.index.course.kana.filter { $0.script == script }
            ForEach(["basic", "voiced", "yoon"], id: \.self) { g in
                let group = ks.filter { $0.group == g }
                if !group.isEmpty {
                    Text(g == "basic" ? "清音" : (g == "voiced" ? "浊音、半浊音" : "拗音")).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: g == "yoon" ? 6 : 5), spacing: 6) {
                        ForEach(group) { k in
                            Button { model.audio.play(k.id, slow: false, fallbackText: k.char) } label: {
                                VStack(spacing: 0) {
                                    Text(k.char).font(.jp(22, .medium)).foregroundStyle(Theme.ink)
                                    Text(k.romaji).font(.system(size: 10)).foregroundStyle(Theme.ink3)
                                }
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(RoundedRectangle(cornerRadius: 8).fill(color(k, l)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 14) {
                legend(Theme.okBg, "熟练"); legend(Color(hex: 0xFFF3D6), "认识但慢"); legend(Theme.badBg, "不熟"); legend(Theme.card, "还没学")
            }
            .font(.system(size: 11)).foregroundStyle(Theme.ink2)
        }
    }

    func color(_ k: Kana, _ l: Learner) -> Color {
        guard let c = l.cards[k.id] else { return Theme.card }
        if l.isKanaMastered(k) { return Theme.okBg }
        if (c.recentAccuracy ?? 0) >= 0.8 { return Color(hex: 0xFFF3D6) }
        return Theme.badBg
    }

    func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 12, height: 12).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line))
            Text(t)
        }
    }
}

/// 随手记：粘贴一句日语，AI 解析成卡片，优先复习。
struct NotesSection: View {
    let model: AppModel
    @State var text = ""
    @State var parsing = false
    @State var error: String?

    var body: some View {
        let notes = model.learner.notes
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "随手记", sub: "网页、邮件、街上看到不懂的日语，粘贴进来，变成卡片优先复习")
            HStack(spacing: 8) {
                TextField("粘贴一句日语", text: $text)
                    .textFieldStyle(.plain).font(.jp(16))
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                    .onSubmit(parse)
                Button { parse() } label: {
                    if parsing { ProgressView().controlSize(.small) } else { Text("解析成卡片") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || parsing)
            }
            if model.tutor == nil {
                Text("解析需要 AI：在设置 → AI 里打开并填好密钥").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.vermilion) }
            ForEach(notes.prefix(8), id: \.id) { n in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let s = n.sentence { FuriganaText(s.tokens, size: 16) } else { Text(n.text).font(.jp(16)) }
                        if let zh = n.zh { Text(zh).font(.system(size: 13)).foregroundStyle(Theme.ink2) }
                        if let e = n.explain, !e.isEmpty { Text(e).font(.system(size: 12)).foregroundStyle(Theme.ink3) }
                    }
                    Spacer()
                    Button { model.audio.speak(n.text) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(.plain).foregroundStyle(Theme.indigo)
                    Button { model.learner.deleteNote(n.id); model.refresh() } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.ink3)
                }
                .card(padding: 12)
            }
        }
    }

    func parse() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let tutor = model.tutor else {
            if model.tutor == nil { error = "先在设置 → AI 里打开并填好密钥" }
            return
        }
        parsing = true; error = nil
        Task { @MainActor in
            do {
                let note = try await tutor.parseNote(t)
                model.learner.saveNote(note)
                text = ""
                model.refresh()
                model.scheduleSync(after: 2)
                model.flash("已加入复习，下次复习先出现")
            } catch {
                self.error = error.localizedDescription
            }
            parsing = false
        }
    }
}

/// 情景陪练对话页。
public struct ChatView: View {
    @Bindable var c: ChatController
    let model: AppModel
    @FocusState var focused: Bool

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { c.close() } label: { Image(systemName: "xmark").foregroundStyle(Theme.ink2) }
                    .buttonStyle(.plain).macShortcut(.escape)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.scene.title).font(.system(size: 15, weight: .semibold))
                    Text("对方：\(c.scene.role)").font(.system(size: 12)).foregroundStyle(Theme.ink2)
                }
                Spacer()
                if !c.finished {
                    Button("结束看纠错") { Task { await c.end() } }.buttonStyle(SecondaryButtonStyle()).disabled(c.userTurns == 0)
                }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(c.messages) { m in bubble(m).id(m.id) }
                        if c.loading { ProgressView().padding(8) }
                        if let e = c.error {
                            HStack { Text(e).font(.system(size: 13)).foregroundStyle(Theme.vermilion); Button("重试") { c.retry() } }
                        }
                        if c.finished { report }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                    .frame(maxWidth: 680).frame(maxWidth: .infinity)
                }
                .onChange(of: c.messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom") } }
            }
            if !c.finished {
                VStack(alignment: .leading, spacing: 6) {
                    if let h = c.hint { Text("提示：\(h)").font(.system(size: 12)).foregroundStyle(Theme.ink3) }
                    HStack(spacing: 8) {
                        Button { toggleMic() } label: {
                            Image(systemName: model.speech.state == .recording ? "stop.circle.fill" : "mic.fill")
                                .font(.system(size: 18)).foregroundStyle(model.speech.state == .recording ? Theme.vermilion : Theme.indigo)
                        }.buttonStyle(.plain)
                        TextField("用日语回答", text: $c.input)
                            .textFieldStyle(.plain).font(.jp(16)).focused($focused)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                            .onSubmit { c.send() }
                        Button("发送") { c.send() }.buttonStyle(SecondaryButtonStyle()).disabled(c.loading)
                    }
                }
                .padding(14)
                .frame(maxWidth: 680).frame(maxWidth: .infinity)
            }
        }
        .background(Theme.paper)
        .onAppear { focused = true }
    }

    func toggleMic() {
        Task { @MainActor in
            if model.speech.state == .recording {
                let t = await model.speech.stop()
                c.input += t
            } else {
                await model.speech.start(hint: nil)
            }
        }
    }

    @ViewBuilder func bubble(_ m: ChatMessage) -> some View {
        let mine = m.role == "user"
        HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 3) {
                if let k = m.kana, !mine, model.settings.showFurigana, k != m.text { Text(k).font(.jp(11)).foregroundStyle(Theme.ink3) }
                Text(m.text).font(.jp(17)).foregroundStyle(Theme.ink).textSelection(.enabled)
                if let zh = m.zh { Text(zh).font(.system(size: 12)).foregroundStyle(Theme.ink2) }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(mine ? Theme.indigo.opacity(0.1) : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
            .onTapGesture { if !mine { model.audio.speak(m.text) } }
            if !mine { Spacer(minLength: 40) }
        }
    }

    var report: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("纠错报告").font(.system(size: 17, weight: .bold))
            if c.reportLoading { ProgressView() }
            if let s = c.summary { Text(s).font(.system(size: 14)).foregroundStyle(Theme.ink2) }
            ForEach(c.corrections, id: \.original) { k in
                VStack(alignment: .leading, spacing: 4) {
                    Text(k.original).font(.jp(15)).strikethrough().foregroundStyle(Theme.ink3)
                    Text(k.better).font(.jp(17, .medium)).foregroundStyle(Theme.greenDark)
                    Text(k.why).font(.system(size: 13)).foregroundStyle(Theme.ink2)
                    Button(c.savedCorrections.contains(k.better) ? "已做成卡片" : "做成卡片") { c.saveCorrection(k) }
                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.indigo)
                        .disabled(c.savedCorrections.contains(k.better))
                }
                .card(padding: 12)
            }
            if !c.reportLoading && c.corrections.isEmpty && c.summary != nil {
                Text("这次没有需要改的地方。").font(.system(size: 14))
            }
            Button("完成") { c.close() }.buttonStyle(PrimaryButtonStyle())
        }
    }
}

/// 听力模式页。
public struct ListeningView: View {
    @Bindable var c: ListeningController
    let model: AppModel

    public var body: some View {
        VStack(spacing: 22) {
            HStack {
                Button { c.close() } label: { Image(systemName: "xmark").foregroundStyle(Theme.ink2) }
                    .buttonStyle(.plain).macShortcut(.escape)
                Spacer()
                Text("听力模式").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(min(c.index + 1, c.items.count))/\(c.items.count)").font(.system(size: 13)).foregroundStyle(Theme.ink2)
            }
            Spacer()
            if c.items.isEmpty {
                Text("还没有学过的句子。先学一节微课再来。").foregroundStyle(Theme.ink2)
            } else if let s = c.current {
                Text(c.phase).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.vermilion)
                if c.showText {
                    FuriganaText(s.tokens, size: 26, showReading: true, alignment: .center)
                    Text(s.zh).font(.system(size: 15)).foregroundStyle(Theme.ink2)
                } else {
                    Text("不看屏幕也行：听完跟着说一遍").font(.system(size: 14)).foregroundStyle(Theme.ink3)
                }
            }
            Spacer()
            HStack(spacing: 36) {
                Button { c.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 24)) }.buttonStyle(.plain)
                Button { c.toggle() } label: {
                    Image(systemName: c.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 64))
                }
                .buttonStyle(.plain).macShortcut(.space)
                Button { c.next() } label: { Image(systemName: "forward.fill").font(.system(size: 24)) }.buttonStyle(.plain)
            }
            .foregroundStyle(Theme.indigo)
            .disabled(c.items.isEmpty)
            Toggle("每句听两遍", isOn: $c.repeatTwice).frame(maxWidth: 260)
            Toggle("显示文字", isOn: $c.showText).frame(maxWidth: 260)
            Text("锁屏和耳机按键也能暂停、切句").font(.system(size: 12)).foregroundStyle(Theme.ink3)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
    }
}
