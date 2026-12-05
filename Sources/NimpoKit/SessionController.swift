import Foundation
import Observation
import NimpoCore

/// 一节课（微课、复习、闪练、假名、跳级测试、对话验收、定位测试）在界面上的状态。
@MainActor @Observable
public final class SessionController: Identifiable {
    public let id = UUID()
    @ObservationIgnored unowned let model: AppModel
    @ObservationIgnored public let runner: SessionRunner
    @ObservationIgnored public let placement: PlacementTest?

    public private(set) var question: Question?
    public private(set) var feedback: Feedback?
    public private(set) var notice: String?            // 开口题换题等提示
    public private(set) var result: StudySession?
    public private(set) var placementResult: PlacementResult?
    public private(set) var markedKnown = false
    public private(set) var flagged = false

    // 作答中的状态
    public var picked: [Choice] = []                     // 拼块题已选的块
    public var typed = ""                                // 打字题
    public var chosenId: String?                         // 选择题
    public var matchLeft: String?                        // 配对题：选中的左边
    public var matchDone: Set<String> = []
    public var matchWrong: Set<String> = []
    public var matchFlash: String?                       // 配错时闪一下
    public var speechHeard: String?
    public var speechFeedback: Feedback?                 // 开口题第一次没过

    // AI 讲解
    public private(set) var aiText: String?
    public private(set) var aiLoading = false

    @ObservationIgnored var questionStart = Date()
    @ObservationIgnored let sessionStart = Date()
    @ObservationIgnored var answered = 0

    init(model: AppModel, runner: SessionRunner, placement: PlacementTest?) {
        self.model = model
        self.runner = runner
        self.placement = placement
        question = runner.current
        questionStart = Date()
        if runner.isFinished { finish() }
    }

    public var kind: SessionKind { runner.kind }
    public var progress: Double { runner.progress }
    public var title: String { placement != nil ? "定位测试" : runner.kind.title }
    public var counter: String { "\(min(runner.position + 1, runner.queue.count)) / \(runner.queue.count)" }
    public var isFinished: Bool { result != nil || placementResult != nil }
    public var elapsed: TimeInterval { Date().timeIntervalSince(sessionStart) }

    var ms: Int { Int(Date().timeIntervalSince(questionStart) * 1000) }

    // MARK: 作答

    public func submit(_ r: Response) {
        guard let q = question, feedback == nil else { return }
        let before = runner.current?.id
        let fb = runner.submit(r, ms: ms)
        answered += 1
        if q.type == .speak {
            if case .skip = r {
                notice = "换成了听力题"
                loadCurrent(keepNotice: true)
                return
            }
            if !fb.correct && fb.canRetry {
                if runner.current?.id != before {
                    // 两次没通过：换成了听选题
                    notice = fb.explanation
                    loadCurrent(keepNotice: true)
                } else {
                    speechFeedback = fb
                }
                return
            }
        }
        feedback = fb
        if q.type.isScored {
            #if os(iOS)
            Haptics.play(fb.correct)
            #endif
        }
    }

    /// 选择题：点选项就提交。
    public func choose(_ id: String) {
        guard feedback == nil else { return }
        chosenId = id
        submit(.choice(id))
    }

    public func checkSequence() {
        submit(.sequence(picked.map(\.text)))
    }

    public func checkTyped() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        submit(.text(t))
    }

    public func tapMatch(left id: String) {
        guard feedback == nil, !matchDone.contains(id) else { return }
        matchLeft = id
    }

    public func tapMatch(right id: String) {
        guard feedback == nil, let left = matchLeft, let q = question else { return }
        if left == id {
            matchDone.insert(id)
            matchLeft = nil
            if matchDone.count == q.pairs.count { submit(.match(wrong: Array(matchWrong))) }
        } else {
            matchWrong.insert(left)
            matchFlash = id
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                self.matchFlash = nil
            }
        }
    }

    public func manualSpeechPass() {
        speechFeedback = nil
        submit(.speech(recognized: speechHeard ?? "", manualPass: true))
    }

    public func speechResult(_ text: String) {
        speechHeard = text
        speechFeedback = nil
        submit(.speech(recognized: text, manualPass: false))
    }

    public func skipSpeaking() {
        speechFeedback = nil
        submit(.skip)
    }

    /// 介绍页“继续”，或答完后“继续”。
    public func next() {
        guard let q = question else { return }
        if !q.type.isScored && feedback == nil {
            _ = runner.submit(.seen, ms: ms)
        }
        model.audio.stop()
        runner.advance()
        loadCurrent(keepNotice: false)
    }

    func loadCurrent(keepNotice: Bool) {
        feedback = nil
        speechFeedback = nil
        speechHeard = nil
        picked = []; typed = ""; chosenId = nil
        matchLeft = nil; matchDone = []; matchWrong = []; matchFlash = nil
        aiText = nil; aiLoading = false
        markedKnown = false; flagged = false
        if !keepNotice { notice = nil }
        question = runner.current
        questionStart = Date()
        if question == nil { finish() }
    }

    // MARK: 反馈里的按钮

    public func markKnown() {
        guard let id = question?.cardId else { return }
        model.learner.markKnown(id)
        markedKnown = true
    }

    public func flag() {
        guard let id = question?.cardId else { return }
        model.learner.flag(id)
        flagged = true
    }

    public func askWhy() {
        guard let q = question, let tutor = model.tutor, aiText == nil, !aiLoading else { return }
        aiLoading = true
        let chosen = feedback?.chosenText
        let level = model.levelDescription
        Task { @MainActor in
            do {
                aiText = try await tutor.explain(question: q, chosen: chosen, learnerLevel: level)
            } catch {
                aiText = "讲解失败：\(error.localizedDescription)"
            }
            aiLoading = false
        }
    }

    // MARK: 结束

    func finish() {
        model.audio.stop()
        if let placement {
            placementResult = placement.finish()
        } else if result == nil {
            result = model.learner.finish(runner)
        }
        model.sessionEnded(result)
    }

    /// 中途退出：已答的题已经保存。
    public func quit() {
        model.audio.stop()
        model.speech.cancel()
        if !isFinished && placement == nil && answered > 0 {
            _ = model.learner.finish(runner)
            model.sessionEnded(nil)
        }
        model.session = nil
        model.tenMinuteMode = false
    }

    public func close() {
        model.session = nil
        if model.tenMinuteMode && !model.tenMinutesLeft { model.tenMinuteMode = false }
    }

    /// 完成页上的明天预告。
    public var tomorrowLine: String {
        let l = model.learner
        let tomorrow = l.clock.endOfDay(l.clock.addDays(1, to: l.now()))
        let due = l.dueCards(at: tomorrow).count
        return due > 0 ? "明天要复习 \(min(due, Learner.maxReviewsPerDay)) 张" : "明天没有到期的复习，可以学新课"
    }
}

#if os(iOS)
import UIKit
enum Haptics {
    static func play(_ ok: Bool) {
        UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error)
    }
}
#endif
