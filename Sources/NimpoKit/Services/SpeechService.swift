import AVFoundation
import Foundation
import Observation
import Speech

/// 开口题：用系统自带的日语语音识别。点一下开始，再点一下结束。
@MainActor @Observable
public final class SpeechService {
    public enum State: Equatable { case idle, recording, processing }

    public private(set) var state: State = .idle
    public private(set) var transcript = ""
    public private(set) var lastError: String?

    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var finalContinuation: CheckedContinuation<Void, Never>?

    public init() {}

    public var isAvailable: Bool { recognizer?.isAvailable ?? false }
    public var supportsOnDevice: Bool { recognizer?.supportsOnDeviceRecognition ?? false }

    public static var authorization: SFSpeechRecognizerAuthorizationStatus { SFSpeechRecognizer.authorizationStatus() }

    public func requestPermission() async -> Bool {
        let speechOK: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speechOK else { lastError = "没有语音识别权限，请在系统设置里打开"; return false }
        let micOK: Bool
        #if os(iOS)
        micOK = await AVAudioApplication.requestRecordPermission()
        #else
        micOK = await AVCaptureDevice.requestAccess(for: .audio)
        #endif
        if !micOK { lastError = "没有麦克风权限，请在系统设置里打开" }
        return micOK
    }

    public func start(hint: String?) async {
        guard state == .idle else { return }
        lastError = nil
        transcript = ""
        guard await requestPermission() else { return }
        guard let recognizer, recognizer.isAvailable else { lastError = "日语语音识别现在不可用"; return }
        AudioServiceSession.prepareForRecording()
        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if let hint { req.contextualStrings = [hint] }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { lastError = "没有找到麦克风"; return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in req.append(buf) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            lastError = "麦克风启动失败：\(error.localizedDescription)"
            return
        }
        self.engine = engine
        self.request = req
        state = .recording
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            Task { @MainActor in
                guard let self else { return }
                if let text { self.transcript = text }
                if isFinal || error != nil {
                    self.finalContinuation?.resume()
                    self.finalContinuation = nil
                }
            }
        }
    }

    /// 结束录音，等识别出最终结果（最多 2.5 秒）。
    public func stop() async -> String {
        guard state == .recording else { return transcript }
        state = .processing
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        request?.endAudio()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            finalContinuation = c
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if let pending = self.finalContinuation { self.finalContinuation = nil; pending.resume() }
            }
        }
        task?.cancel()
        task = nil; request = nil; engine = nil
        state = .idle
        AudioServiceSession.restorePlayback()
        return transcript
    }

    public func cancel() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        task?.cancel()
        task = nil; request = nil; engine = nil
        finalContinuation?.resume(); finalContinuation = nil
        state = .idle
    }
}

enum AudioServiceSession {
    static func prepareForRecording() {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
        try? s.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
    }

    static func restorePlayback() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        #endif
    }
}
