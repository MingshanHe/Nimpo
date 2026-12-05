import Foundation
import MediaPlayer
import Observation
import NimpoCore

/// 听力模式：连播已学的句子，每句后留出跟读的停顿；锁屏和耳机按键可以控制。
@MainActor @Observable
public final class ListeningController: Identifiable {
    public let id = UUID()
    @ObservationIgnored unowned let model: AppModel
    public let items: [Sentence]
    public private(set) var index = 0
    public private(set) var playing = false
    public private(set) var phase = ""          // 正在放 / 跟读 / 再听一遍
    public var repeatTwice = true
    public var showText = false
    @ObservationIgnored var gapTask: Task<Void, Never>?
    @ObservationIgnored let started = Date()
    @ObservationIgnored var playedCount = 0
    @ObservationIgnored var recorded = false

    init(model: AppModel) {
        self.model = model
        let l = model.learner
        // 已学过的句子：快忘的在前，最多 40 句
        let learned = model.index.allSentences.filter { (l.cards[$0.id]?.reps ?? 0) > 0 }
        let sorted = learned.sorted {
            (l.cards[$0.id]?.due ?? .distantFuture) < (l.cards[$1.id]?.due ?? .distantFuture)
        }
        items = Array(sorted.prefix(40))
        setupRemote()
    }

    public var current: Sentence? { index < items.count ? items[index] : nil }
    public var minutes: Int { Int(Date().timeIntervalSince(started) / 60) }

    public func toggle() { playing ? pause() : play() }

    public func play() {
        guard current != nil else { return }
        playing = true
        AudioService.configureSession()
        playCurrent(second: false)
    }

    public func pause() {
        playing = false
        gapTask?.cancel()
        model.audio.stop()
        phase = "已暂停"
        updateNowPlaying()
    }

    public func next() {
        gapTask?.cancel()
        model.audio.stop()
        if index + 1 < items.count { index += 1 } else { index = 0 }
        if playing { playCurrent(second: false) } else { updateNowPlaying() }
    }

    public func previous() {
        gapTask?.cancel()
        model.audio.stop()
        index = max(0, index - 1)
        if playing { playCurrent(second: false) } else { updateNowPlaying() }
    }

    func playCurrent(second: Bool) {
        guard playing, let s = current else { return }
        phase = second ? "再听一遍" : "听"
        updateNowPlaying()
        model.audio.play(s.id, slow: false, fallbackText: s.ja) { [weak self] in
            guard let self, self.playing else { return }
            let gap = max(1.5, self.model.audio.currentDuration * 1.3 + 0.8)
            self.phase = "跟着说"
            self.gapTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
                guard !Task.isCancelled, self.playing else { return }
                if self.repeatTwice && !second {
                    self.playCurrent(second: true)
                } else {
                    self.playedCount += 1
                    self.recordIfNeeded()
                    if self.index + 1 < self.items.count { self.index += 1 } else { self.index = 0 }
                    self.playCurrent(second: false)
                }
            }
        }
    }

    /// 听满 5 分钟或 10 句算一个单元。
    func recordIfNeeded() {
        guard !recorded, Date().timeIntervalSince(started) >= 300 || playedCount >= 10 else { return }
        recorded = true
        let s = StudySession(kind: .listening, refId: nil, startedAt: started, endedAt: Date(), questions: 0, correct: 0,
                             completed: true, deviceId: model.store.deviceId)
        try? model.store.put(s)
        model.learner.reload()
        model.sessionEnded(s)
    }

    public func close() {
        pause()
        recordIfNeeded()
        let c = MPRemoteCommandCenter.shared()
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand, c.previousTrackCommand] {
            cmd.removeTarget(nil)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        model.listening = nil
    }

    func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.play() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
    }

    func updateNowPlaying() {
        guard let s = current else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: s.ja,
            MPMediaItemPropertyArtist: s.zh,
            MPMediaItemPropertyAlbumTitle: "听力模式 \(index + 1)/\(items.count)",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        #if os(macOS)
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        #endif
    }
}
