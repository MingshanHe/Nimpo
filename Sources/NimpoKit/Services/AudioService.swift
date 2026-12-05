import AVFoundation
import Foundation
import NimpoCore

/// 放课程音频；没有音频文件时用系统自带的日语朗读。
@MainActor
public final class AudioService: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()
    private var onFinish: (() -> Void)?
    public var slowByDefault = true
    public private(set) var isPlaying = false
    /// 正在放的音频有多长（秒），听力模式按它留跟读停顿。
    public private(set) var currentDuration: TimeInterval = 0

    public override init() {
        super.init()
        synth.delegate = self
    }

    public static func configureSession(recording: Bool = false) {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(recording ? .playAndRecord : .playback, mode: recording ? .default : .spokenAudio,
                           options: recording ? [.defaultToSpeaker, .allowBluetooth] : [])
        try? s.setActive(true)
        #endif
    }

    public func hasAudio(_ id: String) -> Bool { ContentLocator.audioURL(id) != nil }

    /// 播一条课程音频。slow=nil 时按设置；有慢速版本才用慢速。
    public func play(_ id: String?, slow: Bool? = nil, hasSlow: Bool = true, fallbackText: String? = nil,
                     rate: Float? = nil, onFinish: (() -> Void)? = nil) {
        stop()
        self.onFinish = onFinish
        guard let id else { finish(); return }
        let wantSlow = (slow ?? slowByDefault) && hasSlow
        let url = (wantSlow ? ContentLocator.audioURL(id + "_slow") : nil) ?? ContentLocator.audioURL(id)
        if ProcessInfo.processInfo.environment["NIMPO_DEBUG"] != nil { NSLog("[audio] play \(id) url=\(url?.lastPathComponent ?? "nil")") }
        if let url, let p = try? AVAudioPlayer(contentsOf: url) {
            AudioService.configureSession()
            p.delegate = self
            if let rate { p.enableRate = true; p.rate = rate }
            p.prepareToPlay()
            player = p
            currentDuration = p.duration
            isPlaying = p.play()
            if !isPlaying { finish() }
            return
        }
        if let text = fallbackText {
            speak(text, slow: wantSlow, onFinish: onFinish)
        } else {
            finish()
        }
    }

    /// 系统朗读（陪练回复、随手记里的新句子、缺音频时）。
    public func speak(_ text: String, slow: Bool = false, onFinish: (() -> Void)? = nil) {
        stop()
        self.onFinish = onFinish
        AudioService.configureSession()
        let u = AVSpeechUtterance(string: text)
        u.voice = AudioService.bestJapaneseVoice()
        u.rate = slow ? AVSpeechUtteranceDefaultSpeechRate * 0.75 : AVSpeechUtteranceDefaultSpeechRate * 0.95
        currentDuration = Double(text.count) * (slow ? 0.28 : 0.2)
        isPlaying = true
        synth.speak(u)
    }

    public static func bestJapaneseVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "ja-JP" }
        return voices.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "ja-JP")
    }

    /// 主动停止不触发回调。
    public func stop() {
        if ProcessInfo.processInfo.environment["NIMPO_DEBUG"] != nil { NSLog("[audio] stop") }
        onFinish = nil
        player?.stop(); player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        isPlaying = false
    }

    public func pause() {
        player?.pause()
        if synth.isSpeaking { synth.pauseSpeaking(at: .word) }
        isPlaying = false
    }

    public func resume() {
        if let player { isPlaying = player.play() } else if synth.isPaused { isPlaying = synth.continueSpeaking() }
    }

    private func finish() {
        if ProcessInfo.processInfo.environment["NIMPO_DEBUG"] != nil { NSLog("[audio] finish cb=\(onFinish != nil)") }
        isPlaying = false
        let cb = onFinish
        onFinish = nil
        cb?()
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }
}
