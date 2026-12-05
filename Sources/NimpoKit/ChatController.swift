import Foundation
import Observation
import NimpoCore

/// 情景陪练：AI 扮演场景里的对方，只用学过的词；结束后给纠错报告。
@MainActor @Observable
public final class ChatController: Identifiable {
    public struct Scene: Identifiable, Hashable {
        public var id: String      // 单元 id
        public var title: String
        public var role: String
        public var goal: String
    }

    public let id = UUID()
    @ObservationIgnored unowned let model: AppModel
    public let scene: Scene
    public private(set) var messages: [ChatMessage] = []
    public private(set) var hint: String?
    public private(set) var loading = false
    public private(set) var error: String?
    public private(set) var finished = false
    public private(set) var reportLoading = false
    public private(set) var summary: String?
    public private(set) var corrections: [Correction] = []
    public private(set) var savedCorrections: Set<String> = []
    public var input = ""
    @ObservationIgnored var record: ChatRecord
    @ObservationIgnored let started = Date()

    public static func scenes(_ index: CourseIndex) -> [Scene] {
        index.units.filter { $0.stage >= 1 }.map { u in
            let role = u.dialogue?.lines.first { !$0.isMine }?.role ?? "对方"
            return Scene(id: u.id, title: u.title, role: role, goal: u.goal)
        }
    }

    init(model: AppModel, scene: Scene) {
        self.model = model
        self.scene = scene
        record = ChatRecord(unitId: scene.id, scene: scene.title, startedAt: Date(), updatedAt: Date())
        Task { await self.ask() }
    }

    public var userTurns: Int { messages.filter { $0.role == "user" }.count }

    public func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !loading, !finished else { return }
        input = ""
        messages.append(ChatMessage(role: "user", text: text))
        Task { await ask() }
    }

    func ask() async {
        guard let tutor = model.tutor else { error = "先在设置里打开 AI 并填好 API 密钥"; return }
        loading = true
        error = nil
        do {
            let turn = try await tutor.chatReply(scene: scene.title, role: scene.role, words: model.learnedWords,
                                                 level: model.levelDescription, history: messages)
            messages.append(ChatMessage(role: "assistant", text: turn.ja, kana: turn.kana, zh: turn.zh))
            hint = turn.hint
            model.audio.speak(turn.ja)
            if turn.finished { await end() }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
        save()
    }

    public func retry() { Task { await ask() } }

    public func end() async {
        guard !finished else { return }
        finished = true
        model.audio.stop()
        guard userTurns > 0, let tutor = model.tutor else { save(); return }
        reportLoading = true
        do {
            let r = try await tutor.chatReport(scene: scene.title, history: messages)
            summary = r.summary
            corrections = r.corrections
        } catch {
            summary = "纠错报告没有生成：\(error.localizedDescription)"
        }
        reportLoading = false
        save()
        // 说了 4 句以上算完成一个单元
        if userTurns >= 4 {
            let s = StudySession(kind: .chat, refId: scene.id, startedAt: started, endedAt: Date(), questions: userTurns,
                                 correct: max(0, userTurns - corrections.count), completed: true, deviceId: model.store.deviceId)
            try? model.store.put(s)
            model.learner.reload()
            model.sessionEnded(s)
        }
    }

    /// 把一条纠错做成卡片（经过随手记解析，进入复习）。
    public func saveCorrection(_ c: Correction) {
        guard let tutor = model.tutor, !savedCorrections.contains(c.better) else { return }
        savedCorrections.insert(c.better)
        Task { @MainActor in
            do {
                var note = try await tutor.parseNote(c.better)
                note.explain = [c.why, note.explain].compactMap { $0 }.joined(separator: "\n")
                model.learner.saveNote(note)
                model.refresh()
                model.flash("已加入复习")
            } catch {
                savedCorrections.remove(c.better)
                model.flash("没有保存：\(error.localizedDescription)")
            }
        }
    }

    func save() {
        record.messages = messages
        record.corrections = corrections
        record.updatedAt = Date()
        try? model.store.put(record)
    }

    public func close() {
        model.audio.stop()
        model.chat = nil
    }
}
